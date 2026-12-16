# IRSA for the 9c-ncp-internal cluster (single NCP server nc-internal-1, RKE2).
#
# kube-apiserver signs service-account tokens with issuer
# https://ncp-internal.planetarium.network (RKE2 `service-account-issuer`), and
# serves /.well-known/openid-configuration + /openid/v1/jwks through traefik
# (common/bootstrap-v2/templates/rke2-irsa.yaml, Let's Encrypt cert).
#
# Every role trusts ONLY this provider and ONLY one pinned service account
# (sub + aud), same as the 9c-internal roles. The old internal
# roles (9c-internal-rke2-external-secrets, gke-external-dns, 9c-internal-v2-*)
# are hand-made and are NOT extended with this provider on purpose — while the
# two clusters run side by side, each role stays bound to one cluster.
#
# Order: the cluster must already serve the discovery document (plan reads the
# TLS chain below), then `terraform apply`, then sync the bootstrap app.

locals {
  issuer_host = "ncp-internal.planetarium.network"
  issuer_url  = "https://${local.issuer_host}"
  account_id  = "319679068466"
}

# Pin the ROOT CA of the chain (certificates[0]), not the leaf: a leaf pin
# breaks on every ~60-day Let's Encrypt renewal (happened to the hand-made
# rke2/rke2-main providers).
data "tls_certificate" "issuer" {
  url = "${local.issuer_url}/.well-known/openid-configuration"
}

resource "aws_iam_openid_connect_provider" "ncp_internal" {
  url             = local.issuer_url
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.issuer.certificates[0].sha1_fingerprint]
}

# role name => pinned "system:serviceaccount:<namespace>:<name>" list
locals {
  irsa_roles = {
    # common/bootstrap-v2 external-secrets (ServiceAccount external-secrets/external-secrets)
    "9c-ncp-internal-external-secrets" = ["system:serviceaccount:external-secrets:external-secrets"]
    # common/bootstrap-v2 external-dns + cert-manager (Route53). 9c-internal uses the shared gke-external-dns role.
    "9c-ncp-internal-external-dns" = [
      "system:serviceaccount:external-dns:external-dns",
      "system:serviceaccount:cert-manager:cert-manager",
    ]
    # charts/external-services iap-worker-sa.yaml
    "9c-ncp-internal-iap-worker" = ["system:serviceaccount:9c-external-services:9c-external-services-iap-iam-role"]
    # charts/external-services seasonpass-worker-sa.yaml
    "9c-ncp-internal-seasonpass-worker" = ["system:serviceaccount:9c-external-services:9c-external-services-seasonpass-iam-role"]
    # charts/all-in-one bridge-service.yaml (release heimdall)
    "9c-ncp-internal-bridge-service" = ["system:serviceaccount:heimdall:heimdall-bridge-service"]
  }
}

resource "aws_iam_role" "irsa" {
  for_each = local.irsa_roles
  name     = each.key

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.ncp_internal.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.issuer_host}:aud" = "sts.amazonaws.com"
            "${local.issuer_host}:sub" = each.value
          }
        }
      }
    ]
  })
}

# --- permissions: same as the matching 9c-internal role ---------------------

# = 9c-internal-rke2-external-secrets inline "read-internal-secrets", except the
# bootstrap prefix: clusterName 9c-ncp-internal reads 9c-ncp-internal-rke2/*
# (github-ssh-client, r2-token) instead of 9c-internal-rke2/*.
resource "aws_iam_role_policy" "external_secrets" {
  name = "read-internal-secrets"
  role = aws_iam_role.irsa["9c-ncp-internal-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ReadInternalSecretsOnly"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
          "secretsmanager:ListSecretVersionIds",
        ]
        Resource = [
          "arn:aws:secretsmanager:*:${local.account_id}:secret:9c-internal-v2/*",
          "arn:aws:secretsmanager:*:${local.account_id}:secret:9c-ncp-internal-rke2/*",
          "arn:aws:secretsmanager:*:${local.account_id}:secret:petpop/internal-*",
          "arn:aws:secretsmanager:*:${local.account_id}:secret:ragnarok-breaker/staging-*",
          "arn:aws:secretsmanager:*:${local.account_id}:secret:ragnarok-breaker/dockerhub-*",
        ]
      },
    ]
  })
}

# = gke-external-dns (attached managed policy)
data "aws_iam_policy" "route53_external_dns" {
  name = "route53-external-dns"
}

resource "aws_iam_role_policy_attachment" "external_dns" {
  role       = aws_iam_role.irsa["9c-ncp-internal-external-dns"].name
  policy_arn = data.aws_iam_policy.route53_external_dns.arn
}

# = 9c-internal-v2-iap-worker (attached 9c-iap-kms-policy + inline iap-worker-inline-policy)
data "aws_iam_policy" "iap_kms" {
  name = "9c-iap-kms-policy"
}

resource "aws_iam_role_policy_attachment" "iap_worker_kms" {
  role       = aws_iam_role.irsa["9c-ncp-internal-iap-worker"].name
  policy_arn = data.aws_iam_policy.iap_kms.arn
}

resource "aws_iam_role_policy" "iap_worker" {
  name = "iap-worker-inline-policy"
  role = aws_iam_role.irsa["9c-ncp-internal-iap-worker"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:*"]
        Resource = ["arn:aws:s3:::9c-assets/*", "arn:aws:s3:::9c-assets"]
      },
      {
        Effect   = "Allow"
        Action   = ["cloudfront:CreateInvalidation"]
        Resource = ["arn:aws:cloudfront::${local.account_id}:distribution/E2GXMKAPM5ZJS2"]
      },
    ]
  })
}

# = 9c-internal-v2-seasonpass-worker (attached 9c-seasonpass-kms-policy)
data "aws_iam_policy" "seasonpass_kms" {
  name = "9c-seasonpass-kms-policy"
}

resource "aws_iam_role_policy_attachment" "seasonpass_worker_kms" {
  role       = aws_iam_role.irsa["9c-ncp-internal-seasonpass-worker"].name
  policy_arn = data.aws_iam_policy.seasonpass_kms.arn
}

# = 9c-internal-v2-bridge-service inline "9c-internal-v2-bridge-service-kms"
resource "aws_iam_role_policy" "bridge_service" {
  name = "9c-ncp-internal-bridge-service-kms"
  role = aws_iam_role.irsa["9c-ncp-internal-bridge-service"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["kms:GetPublicKey", "kms:Sign"]
        Resource = [
          "arn:aws:kms:us-east-2:${local.account_id}:key/7b912d9b-b682-4403-a794-2d6421d108c9",
          "arn:aws:kms:us-east-2:${local.account_id}:key/722200cf-4f40-44e9-b227-9b82977a8ca2",
        ]
      },
    ]
  })
}

output "role_arns" {
  value       = { for k, r in aws_iam_role.irsa : k => r.arn }
  description = "9c-ncp-internal/values.yaml, 9c-ncp-internal/network/heimdall.yaml, 9c-ncp-internal/external-services/values.yaml 에 적힌 역할과 같아야 한다"
}
