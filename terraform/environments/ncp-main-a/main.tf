# IRSA for the 9c-ncp-main-a cluster (NCP server nc-main-a, RKE2).
#
# The discovery documents live in the public S3 bucket (same way as pt6), so AWS
# STS does not need to reach the server. They hold public keys only.
#
# Keep the old issuer as the second value: kube-apiserver signs with the first
# and accepts both, so running pods (traefik, argocd ...) are not rejected.
#
# Order (needs an AWS admin to allow the role names below first):
#   1. RKE2 config, two kube-apiserver-arg lines in this order, then restart rke2-server:
#        service-account-issuer=<issuer_url>
#        service-account-issuer=https://kubernetes.default.svc.cluster.local
#   2. EXPECT_NODE=nc-main-a PREFIX=ncp-main-a-oidc scripts/pt6-oidc-sync.sh
#   3. terraform apply
#   4. fill the role ARNs in 9c-ncp-main-a/values.yaml
#
# Roles trust ONLY this provider and ONLY one pinned service account (sub + aud).
# Add permissions when a service that needs them moves here, not before.

locals {
  issuer_host = "9c-cluster-config.s3.us-east-2.amazonaws.com/ncp-main-a-oidc"
  issuer_url  = "https://${local.issuer_host}"
  account_id  = "319679068466"

  irsa_roles = {
    "9c-ncp-main-a-external-secrets" = "system:serviceaccount:external-secrets:external-secrets"
    "9c-ncp-main-a-cert-manager"     = "system:serviceaccount:cert-manager:cert-manager"
    "9c-ncp-main-a-redis-backup"     = "system:serviceaccount:shared-services:redis-durable-backup"
    # Services moved from the old mainnet cluster (12/22). Same permissions as the
    # old roles (9c-main-v2-iap-worker, 9c-main-v2-seasonpass-worker,
    # dcc-bridge-kms-user, 9c-main-v2-bridge-service), which stay for rollback.
    "9c-ncp-main-a-iap-worker"        = "system:serviceaccount:9c-external-services:9c-external-services-iap-iam-role"
    "9c-ncp-main-a-seasonpass-worker" = "system:serviceaccount:9c-external-services:9c-external-services-seasonpass-iam-role"
    "9c-ncp-main-a-dcc-bridge"        = "system:serviceaccount:dcc-bridge:dcc-bridge"
    "9c-ncp-main-a-bridge-service"    = "system:serviceaccount:heimdall:heimdall-bridge-service"
  }

  backup_bucket = "9c-ncp-main-a-backup"
}

# Pin the ROOT CA of the chain (certificates[0]), not the leaf.
data "tls_certificate" "issuer" {
  url = "${local.issuer_url}/.well-known/openid-configuration"
}

resource "aws_iam_openid_connect_provider" "ncp_main_a" {
  url             = local.issuer_url
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.issuer.certificates[0].sha1_fingerprint]
}

resource "aws_iam_role" "irsa" {
  for_each = local.irsa_roles
  name     = each.key

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Federated = aws_iam_openid_connect_provider.ncp_main_a.arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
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

# Node alerts (grafana.nodeAlerting) post to the heimdall mainnet webhook.
resource "aws_iam_role_policy" "external_secrets" {
  name = "read-alert-webhook"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = ["arn:aws:secretsmanager:us-east-2:${local.account_id}:secret:9c-main-v2/heimdall/slack-??????"]
      },
    ]
  })
}

# Ragnarok Breaker (prod-web2, prod-crazygames) and maple-go moved here.
# Same secrets the old cluster reads; all are in us-east-2 with the default key.
resource "aws_iam_role_policy" "external_secrets_rb_maple" {
  name = "read-rb-maple-go"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = [
          for s in [
            "ragnarok-breaker/prod-web2",
            "ragnarok-breaker/prod-crazygames",
            "ragnarok-breaker/dockerhub",
            "maple-go/prod",
          ] : "arn:aws:secretsmanager:us-east-2:${local.account_id}:secret:${s}-??????"
        ]
      },
    ]
  })
}

# Ragnarok Breaker Grafana alerts (contact point ragnarok-infra-alert-slack) read
# slack-webhook-rb from the same secret and region the old cluster reads
# (common/bootstrap-v2/templates/slack-secret.yaml). IAM cannot limit a read to one
# key: this secret also holds the other Slack webhook and a bot token.
resource "aws_iam_role_policy" "external_secrets_rb_alert" {
  name = "read-rb-alert-webhook"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = ["arn:aws:secretsmanager:ap-northeast-2:${local.account_id}:secret:9c-main-v2/slack-??????"]
      },
    ]
  })
}

# Shared disk Redis (9c-ncp-main-a/shared-services/redis-durable.yaml). The password
# is created by hand (not in terraform state).
resource "aws_iam_role_policy" "external_secrets_shared_services" {
  name = "read-shared-services"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = ["arn:aws:secretsmanager:us-east-2:${local.account_id}:secret:9c-main-v2/shared-services/redis-durable-??????"]
      },
    ]
  })
}

# Grafana admin login (ExternalSecret monitoring/grafana-admin, grafana.adminSecret in
# 9c-ncp-main-a/values.yaml). Same account as the old mainnet Grafana; the secret is
# created by hand from the old cluster's monitoring/grafana (not in terraform state).
resource "aws_iam_role_policy" "external_secrets_grafana_admin" {
  name = "read-grafana-admin"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = ["arn:aws:secretsmanager:us-east-2:${local.account_id}:secret:9c-main-v2/monitoring/grafana-admin-??????"]
      },
    ]
  })
}

# Services moved from the old mainnet cluster (12/22): the same secrets the old
# cluster's stores read (ExternalSecrets of the 9c-ncp-main-a apps). Validator and
# seed private keys are not here: they are copied by hand.
resource "aws_iam_role_policy" "external_secrets_services" {
  name = "read-mainnet-services"
  role = aws_iam_role.irsa["9c-ncp-main-a-external-secrets"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource = concat(
          [
            for s in [
              "9c-main-v2/external-services/iap-env",
              "9c-main-v2/external-services/seasonpass-env",
              "9c-main-v2/external-services/ninechronicles-backoffice-env",
              "9c-main-v2/dcc-bridge",
              "9c-main-v2/arena",
              "9c-main-v2/heimdall/arena",
              "9c-main-v2/mimir",
              "9c-main-v2/heimdall/mimir",
              "9c-main-v2/heimdall/bridge",
              "9c-main-v2/heimdall/bridge-env",
              "9c-main-v2/aws-keys",
              "9c-main-v2/heimdall/aws-keys",
              "9c-main-v2/slack",
              "9c-main-v2/shared-services/rmq",
              "9c-main-v2/shared-services/redis",
              "petpop/prod",
            ] : "arn:aws:secretsmanager:us-east-2:${local.account_id}:secret:${s}-??????"
          ],
          [
            for s in [
              "9c-main-v2/portal/env",
              "9c-main-v2/backoffice/env",
            ] : "arn:aws:secretsmanager:ap-northeast-2:${local.account_id}:secret:${s}-??????"
          ],
        )
      },
    ]
  })
}

# Signing roles: same policies as the old roles. Every key policy here has
# "Enable IAM User Permissions" (account root), so no key policy change is needed.
resource "aws_iam_role_policy_attachment" "iap_kms" {
  role       = aws_iam_role.irsa["9c-ncp-main-a-iap-worker"].name
  policy_arn = "arn:aws:iam::${local.account_id}:policy/9c-iap-kms-policy"
}

resource "aws_iam_role_policy" "iap_assets" {
  name = "iap-worker-inline-policy"
  role = aws_iam_role.irsa["9c-ncp-main-a-iap-worker"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:*"]
        Resource = ["arn:aws:s3:::9c-assets/*", "arn:aws:s3:::9c-assets"]
      },
      {
        Effect = "Allow"
        Action = ["cloudfront:CreateInvalidation"]
        Resource = [
          "arn:aws:cloudfront::${local.account_id}:distribution/E29EXK1451ITNB",
          "arn:aws:cloudfront::${local.account_id}:distribution/E2GXMKAPM5ZJS2",
        ]
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "seasonpass_kms" {
  role       = aws_iam_role.irsa["9c-ncp-main-a-seasonpass-worker"].name
  policy_arn = "arn:aws:iam::${local.account_id}:policy/9c-seasonpass-kms-policy"
}

# The old dcc-bridge-kms-user role has no IAM policy: its key policy names the role.
# The new role gets the same key actions through IAM instead.
resource "aws_iam_role_policy" "dcc_bridge_kms" {
  name = "dcc-bridge-kms"
  role = aws_iam_role.irsa["9c-ncp-main-a-dcc-bridge"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign", "kms:Verify"]
        Resource = ["arn:aws:kms:us-east-2:${local.account_id}:key/c86e9902-0c78-4f33-b5d6-ab3e7ec841ab"]
      },
    ]
  })
}

resource "aws_iam_role_policy" "bridge_service_kms" {
  name = "9c-main-v2-bridge-service-policy"
  role = aws_iam_role.irsa["9c-ncp-main-a-bridge-service"].id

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

# Off-server backups (redis-durable RDB, daily CronJob redis-durable-backup).
# The files hold service data (sessions, reward paid markers): private, encrypted,
# kept 14 days. The backup role can only put new objects under its prefix; it
# cannot list, read or delete.
resource "aws_s3_bucket" "backup" {
  bucket = local.backup_bucket
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Refuse any request to the backup bucket that is not over TLS.
resource "aws_s3_bucket_policy" "backup_tls_only" {
  bucket     = aws_s3_bucket.backup.id
  depends_on = [aws_s3_bucket_public_access_block.backup]
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.backup.arn, "${aws_s3_bucket.backup.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }
    ]
  })
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id

  rule {
    id     = "redis-durable-14d"
    status = "Enabled"
    filter {
      prefix = "redis-durable/"
    }
    expiration {
      days = 14
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_iam_role_policy" "redis_backup" {
  name = "put-redis-durable-backup"
  role = aws_iam_role.irsa["9c-ncp-main-a-redis-backup"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:AbortMultipartUpload"]
        Resource = ["${aws_s3_bucket.backup.arn}/redis-durable/*"]
      },
    ]
  })
}

data "aws_route53_zone" "nine_chronicles" {
  name         = "nine-chronicles.com"
  private_zone = false
}

data "aws_route53_zone" "nine_c_gg" {
  name         = "9c.gg"
  private_zone = false
}

data "aws_route53_zone" "planetarium_team" {
  name         = "planetarium.team"
  private_zone = false
}

data "aws_route53_zone" "petpop_fun" {
  name         = "petpop.fun"
  private_zone = false
}

data "aws_route53_zone" "dccnft_com" {
  name         = "dccnft.com"
  private_zone = false
}

data "aws_route53_zone" "planetarium_network" {
  name         = "planetarium.network"
  private_zone = false
}

# cert-manager DNS-01. Only the ACME challenge TXT record: this cluster must not
# be able to change any other mainnet DNS record.
resource "aws_iam_role_policy" "cert_manager" {
  name = "acme-challenge-only"
  role = aws_iam_role.irsa["9c-ncp-main-a-cert-manager"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.nine_chronicles.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = ["_acme-challenge.nine-chronicles.com"]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["TXT"]
          }
        }
      },
      # *.9c.gg (Ragnarok Breaker entries). Same record-name-only limit.
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.nine_c_gg.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = ["_acme-challenge.9c.gg"]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["TXT"]
          }
        }
      },
      # Service certificate (traefik/services-certificate, 12/22 move): one record per zone.
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.planetarium_team.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = ["_acme-challenge.portal.planetarium.team"]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["TXT"]
          }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.petpop_fun.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = ["_acme-challenge.petpop.fun"]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["TXT"]
          }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.dccnft_com.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = ["_acme-challenge.bridge-api.dccnft.com"]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["TXT"]
          }
        }
      },
      # Old Grafana host redirect and the ArgoCD UI.
      {
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = [data.aws_route53_zone.planetarium_network.arn]
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = [
              "_acme-challenge.monitoring.planetarium.network",
              "_acme-challenge.argocd.planetarium.network",
            ]
            "route53:ChangeResourceRecordSetsRecordTypes" = ["TXT"]
          }
        }
      },
      {
        Effect = "Allow"
        Action = ["route53:ListResourceRecordSets"]
        Resource = [
          data.aws_route53_zone.nine_chronicles.arn,
          data.aws_route53_zone.nine_c_gg.arn,
          data.aws_route53_zone.planetarium_team.arn,
          data.aws_route53_zone.petpop_fun.arn,
          data.aws_route53_zone.dccnft_com.arn,
          data.aws_route53_zone.planetarium_network.arn,
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["route53:GetChange"]
        Resource = ["arn:aws:route53:::change/*"]
      },
      {
        Effect   = "Allow"
        Action   = ["route53:ListHostedZonesByName"]
        Resource = ["*"]
      },
    ]
  })
}

output "role_arns" {
  value = { for k, r in aws_iam_role.irsa : k => r.arn }
}
