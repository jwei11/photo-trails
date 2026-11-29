# Production: the site at tripmapper-jw.duckdns.org. Every resource here was first made by
# hand (docs/deploy.md) and adopted with the import blocks in imports.tf, so Terraform now
# describes what exists rather than having created it.
module "site" {
  source = "../modules/site"

  domain        = var.domain
  droplet_name  = "trip-mapper-1"
  firewall_name = "trip-mapper"
  bucket_name   = var.bucket_name
  iam_user_name = "trip-mapper-prod"
  # New with Terraform: created, not imported (docs/terraform.md, "Moving backups").
  backup_bucket_name = "${var.bucket_name}-backups"
  backup_user_name   = "trip-mapper-prod-backup"
  do_region          = var.do_region
  ssh_key_name       = var.ssh_key_name
  budget_email       = var.budget_email
}

variable "domain" {
  type    = string
  default = "tripmapper-jw.duckdns.org"
}

variable "bucket_name" {
  description = "The production bucket, trip-mapper-prod-<initials>."
  type        = string
}

variable "do_region" {
  description = "The region the droplet was created in (its page in the DigitalOcean console)."
  type        = string
}

variable "ssh_key_name" {
  type = string
}

variable "budget_email" {
  type    = string
  default = ""
}

output "ip" {
  value = module.site.ip
}
