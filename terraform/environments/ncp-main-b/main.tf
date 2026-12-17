# IRSA for the 9c-ncp-main-b cluster (NCP server nc-main-b, RKE2).
#
# The discovery documents live in the public S3 bucket (same way as pt6), so AWS
# STS does not need to reach the server. They hold public keys only.
#
# Do this BEFORE the server takes user traffic: changing the issuer makes
# kube-apiserver reject tokens signed for the old issuer, so running pods
# (traefik, argocd, prometheus ...) get 401 until their token is renewed.
#
# Order (needs an AWS admin to allow the role names below first):
#   1. RKE2 config: kube-apiserver-arg service-account-issuer=<issuer_url>,
#      restart rke2-server, then restart every pod that talks to the API server
#   2. EXPECT_NODE=nc-main-b PREFIX=ncp-main-b-oidc scripts/pt6-oidc-sync.sh
#   3. terraform apply
#   4. fill the role ARNs in 9c-ncp-main-b/values.yaml
#
# Roles trust ONLY this provider and ONLY one pinned service account (sub + aud).
# Add permissions when a service that needs them moves here, not before.

locals {
  issuer_host = "9c-cluster-config.s3.us-east-2.amazonaws.com/ncp-main-b-oidc"
  issuer_url  = "https://${local.issuer_host}"
  account_id  = "319679068466"

  irsa_roles = {
    "9c-ncp-main-b-external-secrets" = "system:serviceaccount:external-secrets:external-secrets"
    "9c-ncp-main-b-cert-manager"     = "system:serviceaccount:cert-manager:cert-manager"
  }
}

# Pin the ROOT CA of the chain (certificates[0]), not the leaf.
data "tls_certificate" "issuer" {
  url = "${local.issuer_url}/.well-known/openid-configuration"
}

resource "aws_iam_openid_connect_provider" "ncp_main_b" {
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
        Principal = { Federated = aws_iam_openid_connect_provider.ncp_main_b.arn }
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
  role = aws_iam_role.irsa["9c-ncp-main-b-external-secrets"].id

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

data "aws_route53_zone" "nine_chronicles" {
  name         = "nine-chronicles.com"
  private_zone = false
}

# cert-manager DNS-01. Only the ACME challenge TXT record: this cluster must not
# be able to change any other mainnet DNS record.
resource "aws_iam_role_policy" "cert_manager" {
  name = "acme-challenge-only"
  role = aws_iam_role.irsa["9c-ncp-main-b-cert-manager"].id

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
      {
        Effect   = "Allow"
        Action   = ["route53:ListResourceRecordSets"]
        Resource = [data.aws_route53_zone.nine_chronicles.arn]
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
