terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4"
    }
  }
  required_version = ">= 1.3.6"

  # 9c-ncp-internal(NCP nc-internal-1 RKE2) 전용 IAM(OIDC 공급자 + IRSA 역할)만 담는 상태.
  # 옛 인터널(rke2.planetarium.network) 공급자·역할은 2025-03 손으로 만든 것이라 Terraform 밖이다 — 건드리지 않는다.
  backend "s3" {
    bucket = "9c-tfstates"
    key    = "ncp-internal/oidc-irsa"
    region = "us-east-2"
  }
}

provider "aws" {
  region = "us-east-2"
}
