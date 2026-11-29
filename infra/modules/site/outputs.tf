output "ip" {
  description = "The server's public IPv4: point the DuckDNS name at it."
  value       = digitalocean_droplet.app.ipv4_address
}

output "bucket" {
  value = aws_s3_bucket.photos.bucket
}

output "iam_user" {
  description = "The app's AWS user. Make its access key by hand (docs/terraform.md), never in Terraform."
  value       = aws_iam_user.app.name
}

output "backup_bucket" {
  value = aws_s3_bucket.backups.bucket
}

output "backup_user" {
  description = "Writes the nightly backups. Make its access key by hand, like the app's."
  value       = aws_iam_user.backup.name
}
