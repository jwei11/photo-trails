# Adopting the hand-made production resources. `terraform plan` shows "will be imported"
# for each, and should show no other changes: any difference is something done by hand
# that the code doesn't describe yet, to fix in the code (or in the console) before
# applying. Once applied, these blocks do nothing and can stay as a record.
#
# The ids are in terraform.tfvars (not committed): see docs/terraform.md for where to
# find each one.

import {
  to = module.site.digitalocean_droplet.app
  id = var.droplet_id
}

import {
  to = module.site.digitalocean_firewall.app
  id = var.firewall_id
}

import {
  to = module.site.aws_s3_bucket.photos
  id = var.bucket_name
}

import {
  to = module.site.aws_s3_bucket_public_access_block.photos
  id = var.bucket_name
}

import {
  to = module.site.aws_s3_bucket_cors_configuration.photos
  id = var.bucket_name
}

import {
  to = module.site.aws_iam_user.app
  id = "trip-mapper-prod"
}

import {
  to = module.site.aws_iam_user_policy.app
  id = "trip-mapper-prod:${var.iam_policy_name}"
}

variable "droplet_id" {
  description = "The number in the droplet's URL in the DigitalOcean console."
  type        = string
}

variable "firewall_id" {
  description = "The firewall's id: the UUID in its URL in the DigitalOcean console."
  type        = string
}

variable "iam_policy_name" {
  description = "The name of the inline policy on the trip-mapper-prod IAM user, as made by hand."
  type        = string
}
