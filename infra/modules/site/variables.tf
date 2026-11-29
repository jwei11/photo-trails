variable "domain" {
  description = "The site's address, e.g. tripmapper-jw.duckdns.org. Browsers may upload from it (CORS)."
  type        = string
}

variable "droplet_name" {
  type = string
}

variable "firewall_name" {
  type = string
}

variable "bucket_name" {
  type = string
}

variable "iam_user_name" {
  type = string
}

variable "do_region" {
  description = "DigitalOcean region, near the bucket's AWS region: the worker downloads every original."
  type        = string
  default     = "nyc3"
}

variable "droplet_size" {
  type    = string
  default = "s-1vcpu-1gb" # $6/month
}

variable "ssh_key_name" {
  description = "The name of an SSH key already added to the DigitalOcean account."
  type        = string
}

variable "ssh_allowed_from" {
  description = "Addresses allowed to SSH in. Everywhere by default (keys only, no passwords); narrow it to your own address if it's fixed."
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

variable "allow_destroying_data" {
  description = "Let `terraform destroy` delete a bucket that still has objects. Only ever true for staging."
  type        = bool
  default     = false
}

variable "budget_email" {
  description = "Where the AWS budget alert goes. Empty: no budget."
  type        = string
  default     = ""
}

variable "budget_usd" {
  type    = string
  default = "5"
}

variable "backup_bucket_name" {
  description = "The database backups' own bucket."
  type        = string
}

variable "backup_user_name" {
  description = "The AWS user that writes backups: add and read only, no delete."
  type        = string
}
