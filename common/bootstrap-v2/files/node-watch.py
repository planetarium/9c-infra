import os, re, sys, time, urllib.request

# 노드 감시(읽기만): 1분마다 iSCSI 세션 수와 커널 로그의 디스크 끊김 패턴 건수를, 1시간마다 hold 패키지와 저장소 새 판을
#   Pushgateway 에 올린다. 노드에 쓰지 않고 apt·dpkg 도 실행하지 않는다(파일만 읽음). 판정은 grafana.yaml 의 node-watch-alerts.
NODE = os.environ["NODE_NAME"]
PUSHGATEWAY = os.environ["PUSHGATEWAY_URL"]
REQUIRED = os.environ.get("REQUIRED_HOLDS", "").split()
PKG_INTERVAL = int(os.environ.get("PKG_INTERVAL_SECONDS", "3600"))
TICK = int(os.environ.get("TICK_SECONDS", "60"))
ROOT = os.environ.get("HOST_ROOT", "/host")
STATUS = ROOT + "/var/lib/dpkg/status"
LISTS = ROOT + "/var/lib/apt/lists"
STAMP = ROOT + "/var/lib/apt/periodic/update-success-stamp"
KERN_LOG = ROOT + "/var/log/kern.log"
ISCSI = os.environ.get("ISCSI_SESSION_DIR", "/sys/class/iscsi_session")
# 2026-12-08 오딘 정지 때 커널이 남긴 줄(iscsid 재시작 → 세션 포기 → 오프라인 장치 → ext4 저널 중단).
PATTERNS = {
    "offline_device": "rejecting I/O to offline device",
    "iscsi_session_lost": "Giving up on session",
    "ext4_journal_abort": "Aborting journal on device",
    "ext4_error": "EXT4-fs error",
    "remount_ro": "Remounting filesystem read-only",
}


def order(c):
    # dpkg 의 문자 순서: ~ 가 가장 앞, 그다음 끝(빈 값), 숫자 아닌 글자는 알파벳이 기호보다 앞
    if c == "~":
        return -1
    if c.isdigit():
        return 0
    if not c:
        return 0
    if c.isalpha():
        return ord(c)
    return ord(c) + 256


def cmp_part(a, b):
    i = j = 0
    while i < len(a) or j < len(b):
        diff = 0
        while (i < len(a) and not a[i].isdigit()) or (j < len(b) and not b[j].isdigit()):
            ac = order(a[i]) if i < len(a) else 0
            bc = order(b[j]) if j < len(b) else 0
            if ac != bc:
                return ac - bc
            i += 1
            j += 1
        while i < len(a) and a[i] == "0":
            i += 1
        while j < len(b) and b[j] == "0":
            j += 1
        while i < len(a) and a[i].isdigit() and j < len(b) and b[j].isdigit():
            if not diff:
                diff = ord(a[i]) - ord(b[j])
            i += 1
            j += 1
        if i < len(a) and a[i].isdigit():
            return 1
        if j < len(b) and b[j].isdigit():
            return -1
        if diff:
            return diff
    return 0


def split_version(v):
    epoch, _, rest = v.partition(":") if ":" in v else ("0", "", v)
    upstream, _, revision = rest.rpartition("-") if "-" in rest else (rest, "", "")
    return int(epoch or 0), upstream, revision


def vercmp(a, b):
    ea, ua, ra = split_version(a)
    eb, ub, rb = split_version(b)
    if ea != eb:
        return ea - eb
    return cmp_part(ua, ub) or cmp_part(ra, rb)


def read_status():
    # {패키지: (설치 판, hold 여부)} — 설치된 것만
    pkgs, name, version, status = {}, None, None, None
    with open(STATUS, encoding="utf-8", errors="replace") as f:
        for line in list(f) + [""]:
            line = line.rstrip("\n")
            if not line:
                if name and status and status.split()[-1] == "installed":
                    pkgs[name] = (version or "", status.split()[0] == "hold")
                name = version = status = None
            elif line.startswith("Package: "):
                name = line[9:].strip()
            elif line.startswith("Version: "):
                version = line[9:].strip()
            elif line.startswith("Status: "):
                status = line[8:].strip()
    return pkgs


def newest_in_lists(wanted):
    # apt 목록(*_Packages)에서 패키지마다 가장 높은 판. 압축 목록은 노드 기본 설정이 아니라 건너뛴다.
    best, files = {}, 0
    for fn in sorted(os.listdir(LISTS)):
        if not fn.endswith("_Packages"):
            continue
        try:
            f = open(os.path.join(LISTS, fn), encoding="utf-8", errors="replace")
        except OSError:
            continue
        files += 1
        cur = None
        with f:
            for line in f:
                if line.startswith("Package: "):
                    cur = line[9:].strip()
                elif cur in wanted and line.startswith("Version: "):
                    v = line[9:].strip()
                    if cur not in best or vercmp(v, best[cur]) > 0:
                        best[cur] = v
    return best, files


def last_apt_update():
    try:
        return os.stat(STAMP).st_mtime
    except OSError:
        # apt 정기 갱신 표시가 없으면 가장 최근 InRelease 시각으로 대신한다
        ts = [os.stat(os.path.join(LISTS, fn)).st_mtime for fn in os.listdir(LISTS) if fn.endswith("InRelease")]
        return max(ts) if ts else 0


def esc(v):
    return v.replace("\\", "\\\\").replace('"', '\\"')


def collect_pkgs():
    installed = read_status()
    held = sorted(p for p, (_, h) in installed.items() if h)
    watch = sorted(set(held) | set(REQUIRED))
    newest, files = newest_in_lists(set(watch))
    lines = []
    for p in watch:
        lines.append('node_pkg_held{package="%s",required="%s"} %d'
                     % (esc(p), "true" if p in REQUIRED else "false", 1 if p in held else 0))
        if p in installed:
            cur = installed[p][0]
            cand = newest.get(p, cur)
            up = 1 if vercmp(cand, cur) > 0 else 0
            lines.append('node_pkg_upgrade_available{package="%s",held="%s",installed="%s",candidate="%s"} %d'
                         % (esc(p), "true" if p in held else "false", esc(cur), esc(cand), up))
    lines.append("node_pkg_apt_list_files %d" % files)
    lines.append("node_pkg_apt_last_update_timestamp_seconds %d" % last_apt_update())
    lines.append("node_pkg_last_success_timestamp_seconds %d" % time.time())
    return lines


class KernLog:
    """kern.log 를 tail 하며 패턴별 누적 건수를 센다. 시작할 때는 끝에서부터(과거 줄은 세지 않음).
    logrotate 로 파일이 바뀌면(inode 변경·크기 줄어듦) 옛 파일 나머지를 읽고 새 파일 처음부터 읽는다."""

    def __init__(self, path):
        self.path, self.f, self.ino, self.buf = path, None, None, ""
        self.counts = {k: 0 for k in PATTERNS}
        self.readable = self.opened_once = False
        self._open(seek_end=True)

    def _open(self, seek_end):
        try:
            self.f = open(self.path, encoding="utf-8", errors="replace")
            self.ino = os.fstat(self.f.fileno()).st_ino
            if seek_end:
                self.f.seek(0, os.SEEK_END)
            self.buf, self.readable, self.opened_once = "", True, True
        except OSError as e:
            self.f, self.ino, self.readable = None, None, False
            print("kern.log: %r" % e, file=sys.stderr, flush=True)

    def _drain(self):
        data = self.buf + self.f.read()
        lines = data.split("\n")
        self.buf = lines.pop()  # 끝의 덜 쓴 줄은 다음에
        for line in lines:
            for k, pat in PATTERNS.items():
                if pat in line:
                    self.counts[k] += 1

    def poll(self):
        if self.f is None:
            # 처음 여는 것이면(시작 때 못 읽었음) 끝에서부터 — 과거 줄을 새 이상으로 세지 않는다
            self._open(seek_end=not self.opened_once)
            if self.f is None:
                return
        self._drain()
        try:
            st = os.stat(self.path)
        except OSError:
            return  # 순환 중 잠깐 없음 — 다음 틱에 다시
        if st.st_ino != self.ino or st.st_size < self.f.tell():
            self._drain()
            self.f.close()
            self._open(seek_end=False)
            if self.f is not None:
                self._drain()


def iscsi_sessions():
    try:
        return len([d for d in os.listdir(ISCSI) if d.startswith("session")])
    except FileNotFoundError:
        return 0


def push(body):
    # 노드마다 그룹을 따로 PUT — 그 노드의 이전 값을 통째로 바꾼다(hold 가 풀린 패키지도 0 으로 남는다).
    req = urllib.request.Request("%s/metrics/job/node-watch/instance/%s" % (PUSHGATEWAY, NODE),
                                 data=body.encode(), method="PUT")
    urllib.request.urlopen(req, timeout=20).close()


def main():
    once = "--once" in sys.argv
    kern = KernLog(KERN_LOG)
    pkg_lines, pkg_at = [], 0
    while True:
        started = time.time()
        if started - pkg_at >= PKG_INTERVAL or not pkg_lines:
            try:
                pkg_lines, pkg_at = collect_pkgs(), started
            except Exception as e:
                # 이전 값을 그대로 올린다 — node_pkg_last_success 가 낡아 감시 규칙에 걸린다
                print("pkgs: %r" % e, file=sys.stderr, flush=True)
                pkg_at = started
        try:
            kern.poll()
        except Exception as e:
            kern.readable = False
            print("kern.log poll: %r" % e, file=sys.stderr, flush=True)
        lines = list(pkg_lines)
        lines.append("node_iscsi_sessions %d" % iscsi_sessions())
        lines.append("node_kernel_log_readable %d" % (1 if kern.readable else 0))
        for k, n in kern.counts.items():
            lines.append('node_kernel_log_matches_total{pattern="%s"} %d' % (k, n))
        lines.append("node_watch_last_success_timestamp_seconds %d" % time.time())
        body = "\n".join(lines) + "\n"
        try:
            if "--print" in sys.argv:
                print(body, end="", flush=True)
            else:
                push(body)
        except Exception as e:
            print("push: %r" % e, file=sys.stderr, flush=True)
        if once:
            break
        time.sleep(max(1, TICK - (time.time() - started)))


if __name__ == "__main__":
    main()
