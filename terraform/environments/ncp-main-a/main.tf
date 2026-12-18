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
  }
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

data "aws_route53_zone" "nine_chronicles" {
  name         = "nine-chronicles.com"
  private_zone = false
}

data "aws_route53_zone" "nine_c_gg" {
  name         = "9c.gg"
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
      {
        Effect   = "Allow"
        Action   = ["route53:ListResourceRecordSets"]
        Resource = [data.aws_route53_zone.nine_chronicles.arn, data.aws_route53_zone.nine_c_gg.arn]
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
