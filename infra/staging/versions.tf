terraform {
  required_version = ">= 1.10"
  required_providers {
    digitalocean = { source = "digitalocean/digitalocean", version = "~> 2.0" }
    aws          = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  # State in S3, locked with a lock file next to it (S3's own conditional writes, Terraform
  # 1.10+), so two runs can't change the same environment at once. The bucket is made by
  # infra/bootstrap. Its name is given at init: terraform init -backend-config=../backend.hcl
  backend "s3" {
    key          = "staging/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
}

# Credentials come from the environment, never from files in the repo:
# DIGITALOCEAN_TOKEN, and AWS_PROFILE (or AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY).
provider "digitalocean" {}

provider "aws" {
  region = "us-east-2"
  default_tags {
    tags = { project = "trip-mapper", environment = "staging", managed_by = "terraform" }
  }
}
