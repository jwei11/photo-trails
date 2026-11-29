# One whole environment of the site: the server, its firewall, the photo bucket, the app's
# AWS user, and a budget alarm. infra/prod and infra/staging each use it with their own
# names and their own state, so destroying staging can't touch production.
#
# Not here, on purpose:
# - Access keys and tokens. Terraform state holds every attribute in plain text, so the
#   app's AWS key is made by hand (docs/terraform.md) and goes only in the server's .env.
# - The app itself. Terraform makes the machine; deploy.sh runs a given image on it.
# - DuckDNS, which has no provider: update_dns.sh points the name at the new IP.

terraform {
  required_providers {
    digitalocean = { source = "digitalocean/digitalocean", version = "~> 2.0" }
    aws          = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

# ---- The server --------------------------------------------------------------------------

data "digitalocean_ssh_key" "admin" {
  name = var.ssh_key_name
}

resource "digitalocean_droplet" "app" {
  name       = var.droplet_name
  region     = var.do_region
  size       = var.droplet_size
  image      = "ubuntu-24-04-x64"
  ssh_keys   = [data.digitalocean_ssh_key.admin.id]
  monitoring = true
  ipv6       = false
  # First boot only: what docs/deploy.md step 3 did by hand.
  user_data = file("${path.module}/cloud-init.yaml")

  lifecycle {
    # These only matter when a droplet is created. Changing them would otherwise replace
    # the server (and its database), and the production droplet, imported from the one made
    # by hand, never had this cloud-init. A rebuild is a deliberate destroy and apply.
    ignore_changes = [user_data, image, ssh_keys]
  }
}

# Docker publishes container ports past the server's own firewall (ufw), so this cloud
# firewall is the one that counts.
resource "digitalocean_firewall" "app" {
  name        = var.firewall_name
  droplet_ids = [digitalocean_droplet.app.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = var.ssh_allowed_from
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "80" # Caddy redirects to HTTPS; without it, http:// addresses time out
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }
  inbound_rule {
    protocol         = "udp"
    port_range       = "443" # HTTP/3
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

# ---- Photos and backups ------------------------------------------------------------------

resource "aws_s3_bucket" "photos" {
  bucket = var.bucket_name
  # Holds every user's photos and the database backups: never deleted by a plan that
  # merely renames something. Destroying staging empties its bucket first (docs/terraform.md).
  force_destroy = var.allow_destroying_data
}

resource "aws_s3_bucket_public_access_block" "photos" {
  bucket                  = aws_s3_bucket.photos.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Browsers upload and download directly with presigned URLs, from the site's origin only.
resource "aws_s3_bucket_cors_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  cors_rule {
    allowed_origins = ["https://${var.domain}"]
    allowed_methods = ["GET", "PUT"]
    allowed_headers = ["content-type"]
    max_age_seconds = 3600
  }
}

# ---- The app's AWS identity --------------------------------------------------------------

resource "aws_iam_user" "app" {
  name = var.iam_user_name
}

# Only this bucket, and only what the app does: list it, read, write, delete objects.
resource "aws_iam_user_policy" "app" {
  name = "${var.iam_user_name}-bucket"
  user = aws_iam_user.app.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.photos.arn },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.photos.arn}/*"
      },
    ]
  })
}

# ---- Cost ---------------------------------------------------------------------------------

# An email before AWS costs anything worth noticing. For the whole account, which holds
# only this project, so only production sets it. (DigitalOcean's billing alert has no API:
# it's set once by hand, docs/deploy.md step 1.)
resource "aws_budgets_budget" "monthly" {
  count        = var.budget_email == "" ? 0 : 1
  name         = "${var.droplet_name}-monthly"
  budget_type  = "COST"
  limit_amount = var.budget_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

# ---- Database backups ---------------------------------------------------------------------
#
# Their own bucket, written by their own user, which can add and read backups but has no
# delete permission of any kind. The app's credentials have no access at all. So whoever
# takes over the app can't destroy the backups, and the backup user's key can't either:
# overwriting a backup just makes the old one a previous version, which is kept.
# Retention is the lifecycle rule's job, not the app's.

resource "aws_s3_bucket" "backups" {
  bucket        = var.backup_bucket_name
  force_destroy = var.allow_destroying_data
}

resource "aws_s3_bucket_public_access_block" "backups" {
  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "backups" {
  bucket = aws_s3_bucket.backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket     = aws_s3_bucket.backups.id
  depends_on = [aws_s3_bucket_versioning.backups]
  rule {
    id     = "retention"
    status = "Enabled"
    filter {}
    # A nightly backup is current for 30 days, then kept 60 more as a previous version:
    # three months back in all, and a deleted or overwritten backup can be recovered for
    # 60 days. About 90 small dumps, so cents a month.
    expiration {
      days = 30
    }
    noncurrent_version_expiration {
      noncurrent_days = 60
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 2
    }
  }
}

resource "aws_iam_user" "backup" {
  name = var.backup_user_name
}

resource "aws_iam_user_policy" "backup" {
  name = "${var.backup_user_name}-write-only"
  user = aws_iam_user.backup.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # List and read: restoring needs them, and the data is no secret from the app anyway.
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.backups.arn },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:AbortMultipartUpload"]
        Resource = "${aws_s3_bucket.backups.arn}/*"
      },
    ]
  })
}
