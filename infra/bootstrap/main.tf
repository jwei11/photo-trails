# The bucket that holds the other environments' Terraform state. Made once, by hand:
#   cd infra/bootstrap && terraform init && terraform apply -var state_bucket=trip-mapper-tfstate-<initials>
# Its own state is local (terraform.tfstate here, ignored by git): it's one bucket, and if
# that file is lost, `terraform import aws_s3_bucket.state <name>` gets it back.
terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region = "us-east-2"
  default_tags {
    tags = { project = "trip-mapper", managed_by = "terraform" }
  }
}

variable "state_bucket" {
  type = string
}

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket
  lifecycle {
    prevent_destroy = true # losing state means re-importing everything
  }
}

# Every version of every state file is kept, so a bad apply can be undone by restoring
# the previous state.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "backend_config" {
  value = "bucket = \"${aws_s3_bucket.state.bucket}\""
}
