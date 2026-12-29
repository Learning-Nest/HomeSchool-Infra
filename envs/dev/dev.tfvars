# dev - cheapest possible: burstable database, API scales to zero, free Static Web Apps.
# No secrets in this file. Apply with:  terraform apply -var-file=dev.tfvars   (add -var api_bootstrap=true on the FIRST apply)

environment = "dev"
cost_center = "homeschool-engineering"

# CHANGE ME before the first apply: globally unique suffix (3-6 lowercase letters/digits) for registry, key vault
# and database server names. Never reuse one suffix for two environments in the same tenant.
unique_suffix = "x7k2"

vnet_address_space = "10.10.0.0/16"

registry_sku       = "Basic"
log_retention_days = 30
log_daily_quota_gb = 1 # dev cost guard: logs stop at 1 GB/day

postgres_sku_name              = "B_Standard_B1ms"
postgres_storage_mb            = 32768
postgres_backup_retention_days = 7

key_vault_purge_protection_enabled   = false
key_vault_soft_delete_retention_days = 7

api_min_replicas = 0 # scale to zero: the first request after idle takes a few seconds
api_max_replicas = 2
log_level        = "DEBUG"

otp_provider = "console" # the code is written to the log; read it in Log Analytics
otp_static_test_code = "482915" # every OTP is this fixed code while we finish the real SMS gateway; tell testers to use it
msg91_template_id = "6b33425a064fffc4fd04a833" # used when otp_provider = "msg91"; also set otp_static_test_code = "" then
seed_publish = true

# Local web development against the Azure dev API (dev only).
extra_cors_origins = ["http://localhost:5173", "http://localhost:4173", "https://admin.learnnests.org", "https://www.learnnests.org"]

static_web_app_sku = "Free"

# Email (forgot-password, "Email me a code"): Gmail SMTP with an app password. No password in this file: after the first
# apply, overwrite the smtp-password secret in Key Vault with the account's app password, then restart the API revision.
email_provider = "smtp"
smtp_host      = "smtp.gmail.com"
smtp_port      = 587
smtp_security  = "starttls"
smtp_username  = "verification@learnnests.org"
email_from     = "LearnNest <verification@learnnests.org>"

# Database access from your PC through DBeaver's SSH tunnel (see README, "Reaching the database from your PC").
# To switch it on: set jump_vm_enabled = true and fill in the two lines below, then terraform apply.
#   jump_vm_ssh_public_key   : the contents of your PUBLIC key file (~/.ssh/id_rsa.pub). Not a secret.
#   jump_vm_allowed_ssh_cidrs: your own public IP as x.x.x.x/32 (find it at https://api.ipify.org). Re-apply if it changes.
jump_vm_enabled = false
# jump_vm_ssh_public_key    = "ssh-rsa AAAA... you@laptop"
# jump_vm_allowed_ssh_cidrs = ["203.0.113.7/32"]

# AI pictures (CustomAI). The AI service runs 0 replicas until its pipeline has deployed the first image: after that set
# ai_bootstrap = false. Switch the Generate picture button on with ai_images_enabled = true once the openai-api-key
# secret in Key Vault holds the real key (no key in this file).
ai_bootstrap      = true
ai_min_replicas   = 0
ai_images_enabled = true

# Billing on in dev, so plans and view-only behaviour can be tried.
billing_enforced = true
