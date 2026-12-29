variable "project_id" {
  description = "Google Cloud Project ID hosting these Secret Manager containers"
  type        = string

  validation {
    condition     = length(trimspace(var.project_id)) > 0
    error_message = "project_id must be non-empty."
  }
}

variable "app_name" {
  description = "Short DNS/IAM-safe application prefix (uppercased and hyphen-normalized for Secret Manager IDs)"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,24}$", var.app_name))
    error_message = "app_name must be lowercase alphanumeric/hyphen, 2-25 chars, starting with a letter."
  }
}

variable "envs" {
  description = "Active application environments and their blast-radius tier ('nonprod' or 'prod')"
  type = map(object({
    tier = string
  }))

  validation {
    condition = length(var.envs) > 0 && alltrue([
      for k, e in var.envs :
      contains(["nonprod", "prod"], e.tier)
      && can(regex("^[a-z0-9][a-z0-9_-]{0,31}$", k))
    ])
    error_message = "envs must be non-empty; keys must match ^[a-z0-9][a-z0-9_-]{0,31}$ and tier must be 'nonprod' or 'prod'."
  }
}

variable "crypto_secrets" {
  description = "Per-environment 256-bit auto-generated secrets (<APP>_<NAME>_<ENV>, mounted as <NAME>)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(distinct(var.crypto_secrets)) == length(var.crypto_secrets) && alltrue([for s in var.crypto_secrets : can(regex("^[A-Z][A-Z0-9_]{1,63}$", s))])
    error_message = "crypto_secrets entries must be unique uppercase identifiers matching ^[A-Z][A-Z0-9_]{1,63}$."
  }
}

variable "tier_secrets" {
  description = "Per-tier external provider placeholder secrets (<APP>_<NAME>_<TIER>, populated out-of-band, mounted as <NAME>)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(distinct(var.tier_secrets)) == length(var.tier_secrets) && alltrue([for s in var.tier_secrets : can(regex("^[A-Z][A-Z0-9_]{1,63}$", s))])
    error_message = "tier_secrets entries must be unique uppercase identifiers matching ^[A-Z][A-Z0-9_]{1,63}$."
  }
}

variable "env_secrets" {
  description = "Per-environment external placeholder secrets (<APP>_<NAME>_<ENV>, populated out-of-band, mounted as <NAME>)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(distinct(var.env_secrets)) == length(var.env_secrets) && alltrue([for s in var.env_secrets : can(regex("^[A-Z][A-Z0-9_]{1,63}$", s))])
    error_message = "env_secrets entries must be unique uppercase identifiers matching ^[A-Z][A-Z0-9_]{1,63}$."
  }
}

variable "shared_secrets" {
  description = "App-wide un-suffixed external placeholder secrets (<APP>_<NAME>, populated out-of-band, mounted as <NAME>)"
  type        = list(string)
  default     = []

  validation {
    condition     = length(distinct(var.shared_secrets)) == length(var.shared_secrets) && alltrue([for s in var.shared_secrets : can(regex("^[A-Z][A-Z0-9_]{1,63}$", s))])
    error_message = "shared_secrets entries must be unique uppercase identifiers matching ^[A-Z][A-Z0-9_]{1,63}$."
  }
}
