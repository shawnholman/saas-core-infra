variable "site_id" {
  description = "Canonical site_id declared in saas_core/sites.yaml"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9_]{1,63}$", var.site_id))
    error_message = "site_id must be lowercase alphanumeric/underscore matching ^[a-z][a-z0-9_]{1,63}$ (2-64 chars, starting with a letter, no hyphens)."
  }
}

variable "envs" {
  description = "Active host application environments and optional Control Plane / AI Gateway / JWKS URL overrides"
  type = map(object({
    tier          = string
    saas_core_url = optional(string, "")
    saas_ai_url   = optional(string, "")
    jwks_url      = optional(string, "")
  }))

  validation {
    condition = length(var.envs) > 0 && alltrue([
      for k, e in var.envs : (
        contains(["nonprod", "prod"], e.tier)
        && can(regex("^[a-z0-9][a-z0-9_-]{0,31}$", k))
        && (trimspace(e.saas_core_url) == "" || can(regex("^https://.+", trimspace(e.saas_core_url))))
        && (trimspace(e.saas_ai_url) == "" || can(regex("^https://.+", trimspace(e.saas_ai_url))))
        && (trimspace(e.jwks_url) == "" || can(regex("^https://.+", trimspace(e.jwks_url))))
      )
    ])
    error_message = "envs must be non-empty; keys must match ^[a-z0-9][a-z0-9_-]{0,31}$, tier must be 'nonprod' or 'prod', and optional URL overrides must start with https://."
  }
}

variable "tfstate_bucket" {
  description = "Default GCS bucket storing foundation/infra and saascore/infra Terraform remote state (required when overrides are null)"
  type        = string
  default     = ""
}

variable "foundation_state_bucket" {
  description = "Optional GCS bucket override for Layer 0 foundation remote state (defaults to var.tfstate_bucket)"
  type        = string
  default     = ""
}

variable "foundation_state_prefix" {
  description = "GCS remote state prefix for Layer 0 foundation"
  type        = string
  default     = "foundation/infra"
}

variable "saascore_state_bucket" {
  description = "Optional GCS bucket override for SaaS Core Control Plane remote state (defaults to var.tfstate_bucket)"
  type        = string
  default     = ""
}

variable "saascore_state_prefix" {
  description = "GCS remote state prefix for SaaS Core Control Plane"
  type        = string
  default     = "saascore/infra"
}

variable "require_saascore_state" {
  description = "Read saascore/infra Terraform remote state (default true for backwards compatibility; set false for fully decoupled host apps using custom-domain URL overrides + ES256 JWKS)"
  type        = bool
  default     = true
}

variable "require_jwt_secrets" {
  description = "Fail closed unless saascore/infra exports isolated HS256 JWT secret IDs for every active tier (set false when verifying ES256 JWTs via JWKS)"
  type        = bool
  default     = true
}

variable "require_worker_secrets" {
  description = "Fail closed unless saascore/infra exports isolated internal worker secret IDs for every active tier (set false when worker secrets are managed outside saascore/infra)"
  type        = bool
  default     = true
}

variable "require_identity_tenant" {
  description = "Fail closed unless saascore/infra exports a non-empty identity_platform_tenant_ids[\"<site_id>_<env>\"] entry for every active environment"
  type        = bool
  default     = true
}

variable "require_ai_gateway_url" {
  description = "Fail closed unless every active environment resolves a non-empty AI Gateway URL (set false for apps not using the SaaS Core AI Gateway)"
  type        = bool
  default     = true
}

variable "firebase_project_id" {
  description = "Optional Firebase project ID override exported on context.firebase_project_id (defaults to foundation.project_id when saascore state is enabled, or empty string in decoupled external mode)"
  type        = string
  default     = ""
}

variable "control_plane_url_by_env" {
  description = "Optional per-environment SaaS Core Control Plane base URL overrides (e.g. custom domain https://saas.example.com); takes precedence over remote state"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for _, url in var.control_plane_url_by_env :
      trimspace(url) == "" || can(regex("^https://.+", trimspace(url)))
    ])
    error_message = "All non-empty values in control_plane_url_by_env must start with https://."
  }
}

variable "ai_gateway_url_by_env" {
  description = "Optional per-environment SaaS Core AI Gateway base URL overrides (e.g. custom domain https://saas-ai.example.com); takes precedence over remote state"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for _, url in var.ai_gateway_url_by_env :
      trimspace(url) == "" || can(regex("^https://.+", trimspace(url)))
    ])
    error_message = "All non-empty values in ai_gateway_url_by_env must start with https://."
  }
}

variable "jwks_url_by_env" {
  description = "Optional per-environment RFC 7517 JWKS URL overrides (defaults to <control_plane_url>/.well-known/jwks.json)"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for _, url in var.jwks_url_by_env :
      trimspace(url) == "" || can(regex("^https://.+", trimspace(url)))
    ])
    error_message = "All non-empty values in jwks_url_by_env must start with https://."
  }
}

variable "foundation_override" {
  description = "Optional inline Layer 0 foundation descriptor (bypasses GCS remote state lookup; useful for hermetic tests or non-GCS backends)"
  type = object({
    project_id                         = string
    project_number                     = string
    region                             = string
    vpc_id                             = string
    vpc_name                           = optional(string, "")
    direct_egress_subnet_id            = string
    direct_egress_subnet_name          = optional(string, "")
    direct_egress_cidr                 = optional(string, "10.20.0.0/22")
    cloud_sql_instance_name            = optional(string, "")
    cloud_sql_connection_name          = optional(string, "")
    cloud_sql_private_ip               = optional(string, "")
    db_max_connections                 = optional(number, 0)
    preprovisioned_databases           = optional(list(string), [])
    wif_pool_name                      = string
    wif_provider_name                  = string
    wif_lowercase_repo_attributes      = optional(bool, false)
    cloudscheduler_service_agent_email = optional(string, "")
    cloudrun_service_agent_email       = optional(string, "")
    alert_notification_channel_id      = optional(string, null)
    dockerhub_remote_repo = optional(object({
      repository_id = string
      name          = string
      location      = string
      url           = string
    }), null)
    nonprod_redis = optional(object({
      mode                      = string
      host                      = string
      port                      = number
      client_secret_ids         = map(string)
      client_secret_version_ids = optional(list(string), [])
    }), null)
    prod_redis = optional(object({
      mode                      = string
      host                      = string
      port                      = number
      client_secret_ids         = map(string)
      client_secret_version_ids = optional(list(string), [])
    }), null)
    sdk_registry_refs = optional(object({
      python_repo_id       = optional(string, "")
      python_repo_name     = string
      python_repo_location = string
      python_repo_url      = optional(string, "")
      npm_repo_id          = optional(string, "")
      npm_repo_name        = string
      npm_repo_location    = string
      npm_repo_url         = optional(string, "")
      composer_bucket_name = string
      composer_repo_url    = optional(string, "")
    }), null)
  })
  default = null
}

variable "saascore_override" {
  description = "Optional inline SaaS Core Control Plane outputs descriptor (bypasses GCS remote state lookup; useful for hermetic tests or non-GCS backends)"
  type = object({
    control_plane_secrets = optional(object({
      jwt_secret_ids_by_site_and_tier    = optional(map(map(string)), {})
      worker_secret_ids_by_site_and_tier = optional(map(map(string)), {})
    }), {})
    saascore_service_urls        = optional(map(string), {})
    saascore_ai_service_urls     = optional(map(string), {})
    saascore_public_urls         = optional(map(string), {})
    saascore_ai_public_urls      = optional(map(string), {})
    saascore_jwks_urls           = optional(map(string), {})
    identity_platform_tenant_ids = optional(map(string), {})
  })
  default = null
}
