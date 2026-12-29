variable "name_prefix" {
  description = "Prefix for resource names, for example hs-dev."
  type        = string
}

variable "resource_group_name" {
  description = "Existing resource group."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "infrastructure_subnet_id" {
  description = "Subnet delegated to Microsoft.App/environments."
  type        = string
}

variable "zone_redundancy_enabled" {
  description = "Spread the environment over availability zones (needs the VNet integration used here). Cannot be changed later."
  type        = bool
  default     = false
}

variable "log_analytics_workspace_id" {
  description = "Workspace that receives console and system logs."
  type        = string
}

variable "identity_id" {
  description = "User-assigned managed identity (AcrPull + Key Vault Secrets User). Pass the identity module's id output: it only becomes known after the role assignments have propagated."
  type        = string
}

variable "registry_login_server" {
  description = "Container registry login server."
  type        = string
}

variable "key_vault_secret_ids" {
  description = "Version-less Key Vault secret IDs keyed by secret name: jwt-secret, db-admin-password, db-app-password, otp-webhook-token, smtp-password, msg91-auth-key, customai-api-key, openai-api-key, phone-hash-key, play-service-account."
  type        = map(string)

  validation {
    condition     = alltrue([for k in ["jwt-secret", "db-admin-password", "db-app-password", "otp-webhook-token", "smtp-password", "msg91-auth-key", "customai-api-key", "openai-api-key", "phone-hash-key", "play-service-account"] : contains(keys(var.key_vault_secret_ids), k)])
    error_message = "key_vault_secret_ids must contain jwt-secret, db-admin-password, db-app-password, otp-webhook-token, smtp-password, msg91-auth-key, customai-api-key, openai-api-key, phone-hash-key and play-service-account."
  }
}

# ---- image ------------------------------------------------------------------------------------------------------

variable "api_image" {
  description = <<-EOT
    Image for the API app AND the release job. The default is a public placeholder so the first `terraform apply` works
    before any image exists. After the first apply CI owns the image: both resources use
    lifecycle.ignore_changes on the image, so `az containerapp update --image ...` never shows up as drift and
    Terraform never rolls a deployment back. Changing this value later has no effect on running resources.
  EOT
  type        = string
  default     = "mcr.microsoft.com/k8se/quickstart:latest"
}

variable "target_port" {
  description = "Port the API container listens on (the backend Dockerfile exposes 8000). Probes use the same port."
  type        = number
  default     = 8000
}

variable "bootstrap_mode" {
  description = <<-EOT
    First-apply switch. The placeholder image listens on port 80 and has no /healthz or /readyz, so with real probes it
    could never become ready. In bootstrap mode the API runs with 0 replicas (scale to zero): nothing starts, nothing
    fails, and the apply succeeds. CI's first deployment then creates a healthy revision from the real image. After
    that, apply again with bootstrap_mode = false to get the real min_replicas.
  EOT
  type        = bool
  default     = false
}

# ---- sizing -----------------------------------------------------------------------------------------------------

variable "cpu" {
  description = "vCPU per replica. On the Consumption profile cpu/memory must be a valid pair, for example 0.5 / 1Gi, 1.0 / 2Gi."
  type        = number
  default     = 0.5
}

variable "memory" {
  description = "Memory per replica, for example 1Gi."
  type        = string
  default     = "1Gi"
}

variable "min_replicas" {
  description = "Minimum API replicas (dev 0, nonprod 1, prod 2)."
  type        = number
}

variable "max_replicas" {
  description = "Maximum API replicas."
  type        = number
}

variable "http_concurrent_requests" {
  description = "Scale out when a replica has more than this many concurrent HTTP requests (KEDA http rule)."
  type        = number
  default     = 50
}

variable "job_cpu" {
  description = "vCPU of the release job container."
  type        = number
  default     = 0.5
}

variable "job_memory" {
  description = "Memory of the release job container."
  type        = string
  default     = "1Gi"
}

variable "job_timeout_seconds" {
  description = "Maximum run time of one release job execution."
  type        = number
  default     = 1800
}

# ---- application settings (non-secret) --------------------------------------------------------------------------

variable "app_env" {
  description = "APP_ENV: dev, nonprod or prod. Selects .env.<APP_ENV> inside the image; the variables below override it."
  type        = string

  validation {
    condition     = contains(["dev", "nonprod", "prod"], var.app_env)
    error_message = "app_env must be dev, nonprod or prod."
  }
}

variable "log_level" {
  description = "LOG_LEVEL."
  type        = string
  default     = "INFO"
}

variable "db_host" {
  description = "DB_HOST: private FQDN of the PostgreSQL server."
  type        = string
}

variable "db_port" {
  description = "DB_PORT."
  type        = number
  default     = 5432
}

variable "db_name" {
  description = "DB_NAME."
  type        = string
  default     = "homeschool"
}

variable "db_app_user" {
  description = "DB_USER of the API and APP_DB_USER of the release job: the least-privilege role created by `app.cli release`."
  type        = string
  default     = "homeschool_app"
}

variable "db_admin_user" {
  description = "Database administrator login. Used only by the release job."
  type        = string
  default     = "hsadmin"
}

variable "cors_origins" {
  description = "CORS_ORIGINS: comma separated explicit origins (never *)."
  type        = string

  validation {
    condition     = !can(regex("\\*", var.cors_origins))
    error_message = "cors_origins must list explicit origins; * is refused by the API in nonprod/prod."
  }
}

variable "trusted_hosts" {
  description = "TRUSTED_HOSTS."
  type        = string
  default     = "*"
}

variable "otp_provider" {
  description = "OTP_PROVIDER: console (dev/nonprod), webhook or msg91."
  type        = string

  validation {
    condition     = contains(["console", "webhook", "msg91"], var.otp_provider)
    error_message = "otp_provider must be console, webhook or msg91."
  }
}

variable "otp_webhook_url" {
  description = "OTP_WEBHOOK_URL (https) of the SMS gateway. Required when otp_provider is webhook."
  type        = string
  default     = ""
}

variable "msg91_template_id" {
  description = "MSG91_TEMPLATE_ID: the MSG91 OTP template. Required when otp_provider is msg91."
  type        = string
  default     = ""
}

variable "otp_static_test_code" {
  description = "TESTING ONLY: forces every generated OTP to this fixed value instead of a random one. Must be empty in prod (the API refuses to start otherwise)."
  type        = string
  default     = ""
}

variable "email_provider" {
  description = "EMAIL_PROVIDER: console (the message is written to the log; dev/nonprod only) or smtp (required in prod)."
  type        = string
  default     = "console"

  validation {
    condition     = contains(["console", "smtp"], var.email_provider)
    error_message = "email_provider must be console or smtp."
  }
}

variable "smtp_host" {
  description = "SMTP_HOST, for example smtp.gmail.com. Required when email_provider is smtp."
  type        = string
  default     = ""
}

variable "smtp_port" {
  description = "SMTP_PORT: 587 with starttls, or 465 with ssl."
  type        = number
  default     = 587
}

variable "smtp_security" {
  description = "SMTP_SECURITY: starttls, ssl or none."
  type        = string
  default     = "starttls"

  validation {
    condition     = contains(["starttls", "ssl", "none"], var.smtp_security)
    error_message = "smtp_security must be starttls, ssl or none."
  }
}

variable "smtp_username" {
  description = "SMTP_USERNAME: the mail account to log in as. The password is the smtp-password Key Vault secret."
  type        = string
  default     = ""
}

variable "email_from" {
  description = "EMAIL_FROM, for example: LearnNest <verification@example.org>. Required when email_provider is smtp."
  type        = string
  default     = ""
}

variable "email_brand" {
  description = "EMAIL_BRAND: the app name used in email subjects and bodies."
  type        = string
  default     = "LearnNest"
}

variable "declaration_notice_version" {
  description = "DECLARATION_NOTICE_VERSION."
  type        = string
  default     = "2026-09-draft"
}

variable "min_app_version" {
  description = "MIN_APP_VERSION: oldest mobile app version the API accepts."
  type        = string
  default     = "0.1.0"
}

# ---- billing ----------------------------------------------------------------------------------------------------

variable "billing_enforced" {
  description = "BILLING_ENFORCED: refuse new activities to families without a trial or plan. Leave false until the Play products, the play-service-account secret and the app release are ready."
  type        = bool
  default     = false
}

variable "play_rtdn_audience" {
  description = "PLAY_RTDN_AUDIENCE: audience configured on the Google Pub/Sub push subscription (use the webhook URL)."
  type        = string
  default     = ""
}

variable "play_rtdn_service_account" {
  description = "PLAY_RTDN_SERVICE_ACCOUNT: e-mail of the Google service account Pub/Sub signs its pushes with."
  type        = string
  default     = ""
}

variable "billing_job_cron" {
  description = "When the billing job (reminders, purchase re-checks) runs, in UTC. The default is 09:00 India time."
  type        = string
  default     = "30 3 * * *"
}

variable "storage_account_url" {
  description = "STORAGE_ACCOUNT_URL: Blob endpoint of the activity-pictures storage account (no trailing slash)."
  type        = string
}

variable "storage_container" {
  description = "STORAGE_CONTAINER: private container for activity pictures."
  type        = string
  default     = "activity-images"
}

variable "identity_client_id" {
  description = "AZURE_CLIENT_ID: client ID of the user-assigned managed identity the API uses to reach Blob Storage."
  type        = string
}

variable "seed_bundle_path" {
  description = "SEED_BUNDLE_PATH for the release job (relative to the image's /srv)."
  type        = string
  default     = "seed/launch-bundle.json"
}

variable "seed_publish" {
  description = "SEED_PUBLISH for the release job: publish imported activities immediately (true for dev/nonprod, false for prod)."
  type        = bool
}

# ---- AI service (CustomAI) --------------------------------------------------------------------------------------

variable "ai_image" {
  description = "Image of the AI service app. A public placeholder until the CustomAI pipeline deploys the first real image (lifecycle.ignore_changes on the image, as for the API)."
  type        = string
  default     = "mcr.microsoft.com/k8se/quickstart:latest"
}

variable "ai_target_port" {
  description = "Port the AI service listens on (the CustomAI Dockerfile exposes 8100). Probes use the same port."
  type        = number
  default     = 8100
}

variable "ai_bootstrap_mode" {
  description = "True until the CustomAI pipeline has deployed its first image: the AI app then runs 0 replicas, so the placeholder image never fails its probes. Set false afterwards to get ai_min_replicas."
  type        = bool
  default     = true
}

variable "ai_cpu" {
  description = "vCPU per AI replica (valid Consumption cpu/memory pair)."
  type        = number
  default     = 0.5
}

variable "ai_memory" {
  description = "Memory per AI replica."
  type        = string
  default     = "1Gi"
}

variable "ai_min_replicas" {
  description = "Minimum AI replicas. 0 is fine: a cold start takes seconds and a picture takes much longer to make."
  type        = number
  default     = 0
}

variable "ai_max_replicas" {
  description = "Maximum AI replicas."
  type        = number
  default     = 2
}

variable "ai_image_model" {
  description = "OPENAI_IMAGE_MODEL of the AI service. Empty = the service's own default."
  type        = string
  default     = ""
}

variable "ai_max_concurrent_images" {
  description = "CUSTOMAI_MAX_CONCURRENT_IMAGES: pictures one AI replica makes at the same moment (a technical cap, not a user limit)."
  type        = number
  default     = 2
}

variable "ai_rate_limit_per_minute" {
  description = "CUSTOMAI_RATE_LIMIT_PER_MINUTE per caller address. The only caller is the API, so keep it well above normal use."
  type        = number
  default     = 120
}

variable "ai_images_enabled" {
  description = "AI_IMAGE_ENABLED on the API: shows the Generate picture button to educators. Leave false until the AI service has been checked."
  type        = bool
  default     = false
}

variable "ai_request_timeout_seconds" {
  description = "AI_REQUEST_TIMEOUT_SECONDS: how long the API waits for one picture."
  type        = number
  default     = 150
}

variable "ai_api_max_concurrent_generations" {
  description = "AI_MAX_CONCURRENT_GENERATIONS: pictures one API replica asks for at the same moment."
  type        = number
  default     = 4
}

variable "ai_daily_limit_per_user" {
  description = "AI_IMAGE_DAILY_LIMIT_PER_USER: pictures one person may make per day (IST). 0 = no limit."
  type        = number
  default     = 0
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
}
