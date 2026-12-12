terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.75.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"

  default_tags {
    tags = {
      Project     = "ReleaseGuard"
      Course      = "IT317E"
      UseCase     = "UC03"
      Environment = "prod"
      ManagedBy   = "Terraform"
      Owner       = "Member1"
    }
  }
}