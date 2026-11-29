# Infrastructure as code (M12, pass B)

The resources the site runs on are described in `infra/`. Production was built by hand first
([deploy.md](deploy.md)), and Terraform then adopted it without recreating anything. A second
environment, staging, proves the code can build the whole site from nothing.

```
infra/
  modules/site/   one environment: droplet + cloud-init, firewall, S3 bucket + CORS,
                  the app's IAM user and policy, AWS budget alarm
  prod/           the live site, adopted with import blocks (imports.tf)
  staging/        a throwaway copy: destroy and apply it at will
  bootstrap/      the S3 bucket holding prod's and staging's state
  update_dns.sh   points a DuckDNS name at an environment's IP
```

**Separate folders, not workspaces.** Each environment has its own folder and its own state
file. `terraform destroy` in `infra/staging` can only see staging. With workspaces, the same
command in the wrong workspace would delete production.

**No secrets in state.** Terraform stores every attribute in plain text, so it creates no
access keys or tokens. The app's AWS key is made by hand and goes only in the server's `.env`.
Credentials for running Terraform come from the environment:

```bash
export DIGITALOCEAN_TOKEN=...   # DigitalOcean → API → Generate New Token (read and write)
export AWS_PROFILE=...          # an admin profile from `aws configure`, not the app's user
```

**Not managed here:** DuckDNS (it has no provider; use `update_dns.sh`), DigitalOcean's billing
alert (no API), and the app itself (`deploy.sh` runs an image on the server Terraform made).

## 1. Bootstrap the state bucket (once)

```bash
cd infra/bootstrap
terraform init
terraform apply -var state_bucket=trip-mapper-tfstate-<initials>
cp ../backend.hcl.example ../backend.hcl   # put the bucket name in it
```

## 2. Adopt production (no changes to the live site)

```bash
cd infra/prod
cp terraform.tfvars.example terraform.tfvars   # fill it in, see below
terraform init -backend-config=../backend.hcl
terraform plan
```

Where each value in `terraform.tfvars` comes from:

| Value | Where to find it |
| --- | --- |
| `droplet_id` | The number in the droplet's URL in the DigitalOcean console |
| `firewall_id` | Networking → Firewalls → `trip-mapper`: the UUID in its URL |
| `do_region` | The droplet's page, e.g. NYC3 is `nyc3` |
| `ssh_key_name` | Settings → Security → SSH keys: the key's name |
| `bucket_name` | The production bucket's name in S3 |
| `iam_policy_name` | IAM → Users → `trip-mapper-prod` → Permissions: the inline policy's name |

The plan should say each resource "will be imported", plus a few small in-place updates. Read
every change before applying. Expected ones:
- Tags being added: `project`, `environment`, `managed_by`.
- The budget being created, if `budget_email` is set.
- The firewall gaining ICMP outbound, if it wasn't set by hand.
- The bucket's CORS rule being rewritten to exactly the production origin. If the plan
  removes an origin you still use, add it to the module first.

**Anything that says "must be replaced" means stop.** The droplet ignores changes to its image,
SSH keys and cloud-init for exactly this reason. Then:

```bash
terraform apply
terraform plan    # now: "No changes."
```

## Moving backups to their own bucket

Applying prod creates the backups bucket (`<bucket>-backups`, versioned, kept 30 + 60 days)
and the `trip-mapper-prod-backup` user, which can add and read backups but not delete them.
To start using them:

1. In the AWS console, create an access key for `trip-mapper-prod-backup`.
2. In the server's `.env`, set `BACKUP_BUCKET`, `BACKUP_ACCESS_KEY` and `BACKUP_SECRET_KEY`.
3. Run `./backup.sh`, then check that `docker compose run --rm --no-deps -T api python -m app.backup list`
   lists the new backup from the new bucket.
4. Optional: remove the old `backups/` objects from the photo bucket. The orphan sweep leaves
   them alone, and nothing reads them any more.

## 3. Prove it: build staging from nothing, destroy it, build it again

Staging is the same module with its own names: `trip-mapper-staging` everywhere, its own
bucket, and a second DuckDNS name (add one at duckdns.org, e.g. `tripmapper-jw-staging`). It
costs about a cent an hour while it exists.

```bash
cd infra/staging
cp terraform.tfvars.example terraform.tfvars   # fill it in
terraform init -backend-config=../backend.hcl
terraform apply
DUCKDNS_TOKEN=... ../update_dns.sh tripmapper-jw-staging
```

Then deploy the app to it, as in deploy.md step 3 but with the staging values:
1. Create an access key for the `trip-mapper-staging` IAM user in the AWS console.
2. Wait for the server to finish its first-boot setup. When it's done, this file exists:
   ```bash
   ssh root@<ip> test -f /var/lib/cloud/instance/trip-mapper-ready
   ```
3. Copy the deploy files to the server, write its `.env` (with `DOMAIN` set to the staging
   name), and run `deploy.sh <sha>`.
4. Open `https://<staging domain>`, sign in, and import a photo.

The real test: tear it all down and do it again.

```bash
terraform destroy
terraform apply
```

If it comes back with nothing but the steps above, the infrastructure really is code. Record
how long the rebuild took, apply to working site, in [performance.md](performance.md). Then
`terraform destroy` until next time. Anything you had to do by hand that isn't listed here is a
hidden manual step: add it to the code or to this page.
