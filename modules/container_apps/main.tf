# Container Apps: environment (workload profiles, Consumption), the API app, the private AI service app, and the
# `release` job.
#
# HOW THE IMAGE IS HANDLED (read this before changing anything)
#   * The first `terraform apply` runs before any image exists, so api_image defaults to a public placeholder.
#   * Both the app and the job have `lifecycle { ignore_changes = [template[0].container[0].image] }`. From then on the
#     backend pipeline owns the image: it builds into ACR, updates the job image, runs the job, then runs
#     `az containerapp update --image`. Terraform never sees that as drift and never reverts it.
#   * Everything else in the template (env vars, probes, scale rules, secrets) stays under Terraform control, and a
#     Terraform change that creates a new revision keeps the image CI last deployed (the ignored attribute keeps the
#     value from the refreshed state).
#
# SECRETS
#   No secret value is ever passed to Container Apps by Terraform. Each secret is a Key Vault reference
#   (key_vault_secret_id + identity); environment variables point at the secret name (secret_name). The platform
#   resolves the current secret version when a revision starts, so after rotating a secret in Key Vault restart the
#   revision (az containerapp revision restart) to pick it up.

locals {
  # Non-secret settings shared by the API and the release job. Every name must be a field of app/config.py Settings
  # (tools/check-consistency.py checks this). The release job needs the same set because `app.cli release` builds
  # Settings first, and the strict production validation applies to it as well.
  common_env = {
    APP_ENV                    = var.app_env
    LOG_LEVEL                  = var.log_level
    LOG_JSON                   = "true"
    DB_HOST                    = var.db_host
    DB_PORT                    = tostring(var.db_port)
    DB_NAME                    = var.db_name
    DB_SSLMODE                 = "require"
    CORS_ORIGINS               = var.cors_origins
    TRUSTED_HOSTS              = var.trusted_hosts
    OTP_PROVIDER               = var.otp_provider
    OTP_WEBHOOK_URL            = var.otp_webhook_url
    OTP_STATIC_TEST_CODE       = var.otp_static_test_code
    MSG91_TEMPLATE_ID          = var.msg91_template_id
    EMAIL_PROVIDER             = var.email_provider
    SMTP_HOST                  = var.smtp_host
    SMTP_PORT                  = tostring(var.smtp_port)
    SMTP_SECURITY              = var.smtp_security
    SMTP_USERNAME              = var.smtp_username
    EMAIL_FROM                 = var.email_from
    EMAIL_BRAND                = var.email_brand
    DECLARATION_NOTICE_VERSION = var.declaration_notice_version
    MIN_APP_VERSION            = var.min_app_version
    BILLING_ENFORCED           = tostring(var.billing_enforced)
    PLAY_RTDN_AUDIENCE         = var.play_rtdn_audience
    PLAY_RTDN_SERVICE_ACCOUNT  = var.play_rtdn_service_account
    # Activity pictures: private Blob container, reached with the managed identity (no key). AZURE_CLIENT_ID tells the
    # Azure SDK which of the app's identities to use (it is user-assigned).
    STORAGE_BACKEND     = "azure"
    STORAGE_ACCOUNT_URL = var.storage_account_url
    STORAGE_CONTAINER   = var.storage_container
    AZURE_CLIENT_ID     = var.identity_client_id
    # .env.dev sets EXPOSE_DEV_OTP=true for laptops; in Azure it is always off (the API refuses it in nonprod/prod).
    EXPOSE_DEV_OTP = "false"
  }

  api_env = merge(local.common_env, {
    DB_USER = var.db_app_user
    # .env.dev seeds on startup; deployed environments seed only through the release job.
    SEED_ON_STARTUP = "false"
    # AI pictures: the API calls the private AI service over the environment's internal network (never the internet).
    AI_IMAGE_ENABLED              = tostring(var.ai_images_enabled)
    AI_SERVICE_URL                = "https://${azurerm_container_app.ai.ingress[0].fqdn}"
    AI_REQUEST_TIMEOUT_SECONDS    = tostring(var.ai_request_timeout_seconds)
    AI_MAX_CONCURRENT_GENERATIONS = tostring(var.ai_api_max_concurrent_generations)
    AI_IMAGE_DAILY_LIMIT_PER_USER = tostring(var.ai_daily_limit_per_user)
  })

  # Environment variable -> Container App secret (which is a Key Vault reference of the same name).
  api_secret_env = {
    MSG91_AUTH_KEY = "msg91-auth-key"
    DB_PASSWORD       = "db-app-password"
    JWT_SECRET        = "jwt-secret"
    OTP_WEBHOOK_TOKEN = "otp-webhook-token"
    SMTP_PASSWORD     = "smtp-password"
    # Shared key the API sends to the AI service (the AI service holds the same secret as CUSTOMAI_API_KEY).
    AI_SERVICE_API_KEY = "customai-api-key"
    # Billing: one free trial per phone number, and checking purchases with Google Play.
    PHONE_HASH_KEY            = "phone-hash-key"
    PLAY_SERVICE_ACCOUNT_JSON = "play-service-account"
  }

  # The release job connects as the ADMIN login (migrations, role creation) and hands the app password to
  # `app.cli release`, which creates/refreshes the homeschool_app role.
  job_env = merge(local.common_env, {
    DB_USER          = var.db_admin_user
    APP_DB_USER      = var.db_app_user
    SEED_BUNDLE_PATH = var.seed_bundle_path
    SEED_PUBLISH     = tostring(var.seed_publish)
  })

  job_secret_env = {
    MSG91_AUTH_KEY = "msg91-auth-key"
    DB_PASSWORD     = "db-admin-password"
    APP_DB_PASSWORD = "db-app-password"
    JWT_SECRET      = "jwt-secret"
    # The release job builds Settings too, and Settings insists on a password whenever SMTP_USERNAME is set.
    SMTP_PASSWORD = "smtp-password"
    # Also required by Settings once BILLING_ENFORCED is true.
    PHONE_HASH_KEY            = "phone-hash-key"
    PLAY_SERVICE_ACCOUNT_JSON = "play-service-account"
  }

  # The billing job runs as the API's least-privilege role, with what the API needs to send mail and call Google.
  billing_secret_env = {
    MSG91_AUTH_KEY = "msg91-auth-key"
    DB_PASSWORD               = "db-app-password"
    JWT_SECRET                = "jwt-secret"
    OTP_WEBHOOK_TOKEN         = "otp-webhook-token"
    SMTP_PASSWORD             = "smtp-password"
    PHONE_HASH_KEY            = "phone-hash-key"
    PLAY_SERVICE_ACCOUNT_JSON = "play-service-account"
  }

  # The AI service (CustomAI). Its names are CustomAI's own settings, not backend-api Settings fields.
  ai_env = {
    CUSTOMAI_ENV                   = var.app_env
    OPENAI_IMAGE_MODEL             = var.ai_image_model
    CUSTOMAI_MAX_CONCURRENT_IMAGES = tostring(var.ai_max_concurrent_images)
    CUSTOMAI_RATE_LIMIT_PER_MINUTE = tostring(var.ai_rate_limit_per_minute)
  }

  ai_secret_env = {
    CUSTOMAI_API_KEY = "customai-api-key"
    OPENAI_API_KEY   = "openai-api-key"
  }

  api_secrets = { for name in distinct(values(local.api_secret_env)) : name => var.key_vault_secret_ids[name] }
  job_secrets = { for name in distinct(values(local.job_secret_env)) : name => var.key_vault_secret_ids[name] }
  billing_secrets = { for name in distinct(values(local.billing_secret_env)) : name => var.key_vault_secret_ids[name] }
  ai_secrets  = { for name in distinct(values(local.ai_secret_env)) : name => var.key_vault_secret_ids[name] }

  # Bootstrap mode (placeholder image) runs no replicas at all, see variable bootstrap_mode.
  effective_min_replicas    = var.bootstrap_mode ? 0 : var.min_replicas
  effective_ai_min_replicas = var.ai_bootstrap_mode ? 0 : var.ai_min_replicas
}

resource "azurerm_container_app_environment" "this" {
  name                = "cae-${var.name_prefix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  infrastructure_subnet_id       = var.infrastructure_subnet_id
  internal_load_balancer_enabled = false
  zone_redundancy_enabled        = var.zone_redundancy_enabled

  logs_destination           = "log-analytics"
  log_analytics_workspace_id = var.log_analytics_workspace_id

  # Workload-profiles environment with the pay-per-use Consumption profile (no dedicated nodes to pay for).
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
}

resource "azurerm_container_app" "api" {
  name                         = "ca-${var.name_prefix}-api"
  container_app_environment_id = azurerm_container_app_environment.this.id
  resource_group_name          = var.resource_group_name
  revision_mode                = "Single" # a new revision only takes traffic once it passes its probes
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity_id]
  }

  registry {
    server   = var.registry_login_server
    identity = var.identity_id
  }

  dynamic "secret" {
    for_each = local.api_secrets

    content {
      name                = secret.key
      key_vault_secret_id = secret.value
      identity            = var.identity_id
    }
  }

  ingress {
    external_enabled           = true
    target_port                = var.target_port
    transport                  = "auto"
    allow_insecure_connections = false # plain HTTP is redirected to HTTPS

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = local.effective_min_replicas
    max_replicas = var.max_replicas

    http_scale_rule {
      name                = "http-concurrency"
      concurrent_requests = tostring(var.http_concurrent_requests)
    }

    container {
      name   = "api"
      image  = var.api_image
      cpu    = var.cpu
      memory = var.memory

      dynamic "env" {
        for_each = { for k, v in local.api_env : k => v if v != "" }

        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.api_secret_env

        content {
          name        = env.key
          secret_name = env.value
        }
      }

      # Startup: gives a cold start up to 2 minutes (24 x 5 s) before the revision is declared failed.
      startup_probe {
        transport               = "HTTP"
        port                    = var.target_port
        path                    = "/healthz"
        interval_seconds        = 5
        timeout                 = 3
        failure_count_threshold = 24
      }

      # Liveness: the process is up (no dependencies touched) - a failure restarts the container.
      liveness_probe {
        transport               = "HTTP"
        port                    = var.target_port
        path                    = "/healthz"
        interval_seconds        = 30
        timeout                 = 3
        failure_count_threshold = 3
      }

      # Readiness: the database answers - a failure takes the replica out of rotation without restarting it.
      readiness_probe {
        transport               = "HTTP"
        port                    = var.target_port
        path                    = "/readyz"
        interval_seconds        = 10
        timeout                 = 5
        failure_count_threshold = 3
        success_count_threshold = 1
      }
    }
  }

  lifecycle {
    # CI deploys new images with `az containerapp update --image`; do not treat that as drift.
    ignore_changes = [template[0].container[0].image]
  }
}

# The AI service (CustomAI): turns a description into a picture by calling OpenAI. It has NO public address: ingress is
# internal to the Container Apps environment, so only the API (same environment) can reach it, and it still demands the
# shared X-API-Key. Image handling is the same as for the API: a placeholder first, then the CustomAI pipeline owns it.
resource "azurerm_container_app" "ai" {
  name                         = "ca-${var.name_prefix}-ai"
  container_app_environment_id = azurerm_container_app_environment.this.id
  resource_group_name          = var.resource_group_name
  revision_mode                = "Single"
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity_id]
  }

  registry {
    server   = var.registry_login_server
    identity = var.identity_id
  }

  dynamic "secret" {
    for_each = local.ai_secrets

    content {
      name                = secret.key
      key_vault_secret_id = secret.value
      identity            = var.identity_id
    }
  }

  ingress {
    external_enabled           = false # reachable only from inside the environment
    target_port                = var.ai_target_port
    transport                  = "auto"
    allow_insecure_connections = false

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = local.effective_ai_min_replicas
    max_replicas = var.ai_max_replicas

    http_scale_rule {
      name                = "http-concurrency"
      concurrent_requests = tostring(var.ai_max_concurrent_images * 2)
    }

    container {
      name   = "ai"
      image  = var.ai_image
      cpu    = var.ai_cpu
      memory = var.ai_memory

      dynamic "env" {
        for_each = { for k, v in local.ai_env : k => v if v != "" }

        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.ai_secret_env

        content {
          name        = env.key
          secret_name = env.value
        }
      }

      startup_probe {
        transport               = "HTTP"
        port                    = var.ai_target_port
        path                    = "/healthz"
        interval_seconds        = 5
        timeout                 = 3
        failure_count_threshold = 24
      }

      liveness_probe {
        transport               = "HTTP"
        port                    = var.ai_target_port
        path                    = "/healthz"
        interval_seconds        = 30
        timeout                 = 3
        failure_count_threshold = 3
      }

      readiness_probe {
        transport               = "HTTP"
        port                    = var.ai_target_port
        path                    = "/readyz"
        interval_seconds        = 10
        timeout                 = 5
        failure_count_threshold = 3
        success_count_threshold = 1
      }
    }
  }

  lifecycle {
    # The CustomAI pipeline deploys new images with `az containerapp update --image`; do not treat that as drift.
    ignore_changes = [template[0].container[0].image]
  }
}

# Manual-trigger job: `python -m app.cli release` (migrations + least-privilege role + seed). CI updates its image
# to the new build and starts it BEFORE switching the API to that image.
resource "azurerm_container_app_job" "release" {
  name                         = "caj-${var.name_prefix}-release"
  location                     = var.location
  resource_group_name          = var.resource_group_name
  container_app_environment_id = azurerm_container_app_environment.this.id
  replica_timeout_in_seconds   = var.job_timeout_seconds
  replica_retry_limit          = 0 # a failed migration is not retried blindly
  tags                         = var.tags

  manual_trigger_config {
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity_id]
  }

  registry {
    server   = var.registry_login_server
    identity = var.identity_id
  }

  dynamic "secret" {
    for_each = local.job_secrets

    content {
      name                = secret.key
      key_vault_secret_id = secret.value
      identity            = var.identity_id
    }
  }

  template {
    container {
      name    = "release"
      image   = var.api_image
      cpu     = var.job_cpu
      memory  = var.job_memory
      command = ["python", "-m", "app.cli", "release"]

      dynamic "env" {
        for_each = { for k, v in local.job_env : k => v if v != "" }

        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.job_secret_env

        content {
          name        = env.key
          secret_name = env.value
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }
}

# Daily: reminder emails 7 days and 1 day before access ends, and a re-check of purchases with Google Play (which also
# retries acknowledgements: Google refunds a purchase left unacknowledged for 3 days). The backend pipeline keeps its
# image in step with the API's.
resource "azurerm_container_app_job" "billing" {
  name                         = "caj-${var.name_prefix}-billing"
  location                     = var.location
  resource_group_name          = var.resource_group_name
  container_app_environment_id = azurerm_container_app_environment.this.id
  replica_timeout_in_seconds   = var.job_timeout_seconds
  replica_retry_limit          = 1
  tags                         = var.tags

  schedule_trigger_config {
    cron_expression          = var.billing_job_cron
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity_id]
  }

  registry {
    server   = var.registry_login_server
    identity = var.identity_id
  }

  dynamic "secret" {
    for_each = local.billing_secrets

    content {
      name                = secret.key
      key_vault_secret_id = secret.value
      identity            = var.identity_id
    }
  }

  template {
    container {
      name    = "billing"
      image   = var.api_image
      cpu     = var.job_cpu
      memory  = var.job_memory
      command = ["python", "-m", "app.cli", "billing-jobs"]

      dynamic "env" {
        for_each = { for k, v in merge(local.common_env, { DB_USER = var.db_app_user }) : k => v if v != "" }

        content {
          name  = env.key
          value = env.value
        }
      }

      dynamic "env" {
        for_each = local.billing_secret_env

        content {
          name        = env.key
          secret_name = env.value
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }
}
