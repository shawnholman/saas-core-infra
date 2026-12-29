# ==============================================================================
# Optional Declarative Application Secret Manager Lifecycle Helper
# Provisions 4 disjoint secret scopes for a host application:
# - crypto_secrets: per-env 256-bit random hex (<APP>_<NAME>_<ENV>)
# - tier_secrets:   per-tier out-of-band placeholders (<APP>_<NAME>_<TIER>)
# - env_secrets:    per-env out-of-band placeholders (<APP>_<NAME>_<ENV>)
# - shared_secrets: app-wide out-of-band placeholders (<APP>_<NAME>)
# ==============================================================================
locals {
  app_upper    = upper(replace(var.app_name, "-", "_"))
  active_tiers = distinct([for _, cfg in var.envs : cfg.tier])

  all_declared_names = concat(
    var.crypto_secrets,
    var.tier_secrets,
    var.env_secrets,
    var.shared_secrets,
  )

  crypto_env_vars_by_env = {
    for env_key in keys(var.envs) : env_key => {
      for name in var.crypto_secrets :
      name => "${local.app_upper}_${name}_${upper(replace(env_key, "-", "_"))}"
    }
  }

  tier_env_vars_by_env = {
    for env_key, cfg in var.envs : env_key => {
      for name in var.tier_secrets :
      name => "${local.app_upper}_${name}_${upper(cfg.tier)}"
    }
  }

  env_secret_vars_by_env = {
    for env_key in keys(var.envs) : env_key => {
      for name in var.env_secrets :
      name => "${local.app_upper}_${name}_${upper(replace(env_key, "-", "_"))}"
    }
  }

  shared_secret_env_vars = {
    for name in var.shared_secrets :
    name => "${local.app_upper}_${name}"
  }

  secret_env_vars_by_env = {
    for env_key in keys(var.envs) : env_key => merge(
      local.crypto_env_vars_by_env[env_key],
      local.tier_env_vars_by_env[env_key],
      local.env_secret_vars_by_env[env_key],
      local.shared_secret_env_vars,
    )
  }

  normalized_env_slugs = [for env_key in keys(var.envs) : upper(replace(env_key, "-", "_"))]

  crypto_secret_id_list   = flatten([for m in values(local.crypto_env_vars_by_env) : values(m)])
  tier_secret_id_list     = flatten([for tier in local.active_tiers : [for name in var.tier_secrets : "${local.app_upper}_${name}_${upper(tier)}"]])
  env_secret_id_list      = flatten([for m in values(local.env_secret_vars_by_env) : values(m)])
  shared_secret_id_list   = values(local.shared_secret_env_vars)
  all_rendered_secret_ids = concat(local.crypto_secret_id_list, local.tier_secret_id_list, local.env_secret_id_list, local.shared_secret_id_list)
  crypto_secret_ids       = toset(local.crypto_secret_id_list)
  placeholder_secret_ids  = toset(concat(local.tier_secret_id_list, local.env_secret_id_list, local.shared_secret_id_list))
  all_secret_ids          = setunion(local.crypto_secret_ids, local.placeholder_secret_ids)
}

resource "terraform_data" "secrets_guard" {
  lifecycle {
    precondition {
      condition     = length(distinct(local.all_declared_names)) == length(local.all_declared_names)
      error_message = "Secret names must be pairwise disjoint across crypto_secrets, tier_secrets, env_secrets, and shared_secrets."
    }
    precondition {
      condition     = length(distinct(local.normalized_env_slugs)) == length(local.normalized_env_slugs)
      error_message = "Environment keys must remain unique after normalizing hyphens to underscores (e.g. 'staging-1' and 'staging_1' would collide in Secret Manager)."
    }
    precondition {
      condition     = length(setintersection(local.crypto_secret_ids, local.placeholder_secret_ids)) == 0
      error_message = "Rendered Secret Manager IDs for crypto_secrets must not collide with placeholder secrets across tier_secrets, env_secrets, or shared_secrets."
    }
    precondition {
      condition     = length(distinct(local.all_rendered_secret_ids)) == length(local.all_rendered_secret_ids)
      error_message = "Rendered Secret Manager IDs must be globally unique across crypto_secrets, tier_secrets, env_secrets, and shared_secrets."
    }
  }
}

resource "random_id" "crypto_secrets" {
  for_each    = local.crypto_secret_ids
  byte_length = 32
}

resource "google_secret_manager_secret" "managed" {
  for_each  = local.all_secret_ids
  project   = var.project_id
  secret_id = each.value

  replication {
    auto {}
  }

  depends_on = [terraform_data.secrets_guard]
}

resource "google_secret_manager_secret_version" "crypto_versions" {
  for_each    = local.crypto_secret_ids
  secret      = google_secret_manager_secret.managed[each.value].id
  secret_data = random_id.crypto_secrets[each.value].hex
}

# Initial whitespace placeholder versions allow Cloud Run containers to boot on
# initial bootstrap apply; operators populate real keys out-of-band via
# `gcloud secrets versions add`.
resource "google_secret_manager_secret_version" "placeholder_versions" {
  for_each    = local.placeholder_secret_ids
  secret      = google_secret_manager_secret.managed[each.value].id
  secret_data = " "

  lifecycle {
    ignore_changes = [secret_data]
  }
}
