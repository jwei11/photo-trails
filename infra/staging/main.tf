# Staging: a second, throwaway copy of the site, for proving the code can build an
# environment from nothing: `terraform destroy && terraform apply` and it works again.
# Same module as production, its own names and its own state. It costs about $0.01 an hour
# while it exists; destroy it when done (docs/terraform.md).
module "site" {
  source = "../modules/site"

  domain                = var.domain
  droplet_name          = "trip-mapper-staging"
  firewall_name         = "trip-mapper-staging"
  bucket_name           = var.bucket_name
  iam_user_name         = "trip-mapper-staging"
  backup_bucket_name    = "${var.bucket_name}-backups"
  backup_user_name      = "trip-mapper-staging-backup"
  ssh_key_name          = var.ssh_key_name
  allow_destroying_data = true # nothing in staging is worth keeping
}

variable "domain" {
  description = "A second DuckDNS name for staging, e.g. tripmapper-jw-staging.duckdns.org."
  type        = string
}

variable "bucket_name" {
  description = "Bucket names are global across AWS: trip-mapper-staging-<initials>."
  type        = string
}

variable "ssh_key_name" {
  type = string
}

output "ip" {
  value = module.site.ip
}

output "bucket" {
  value = module.site.bucket
}
