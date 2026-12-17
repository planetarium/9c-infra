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

  # 9c-ncp-main-a(NCP nc-main-a RKE2) 전용 IAM(OIDC 공급자 + IRSA 역할)만 담는 상태.
  backend "s3" {
    bucket = "9c-tfstates"
    key    = "ncp-main-a/oidc-irsa"
    region = "us-east-2"
  }
}

provider "aws" {
  region = "us-east-2"
}
