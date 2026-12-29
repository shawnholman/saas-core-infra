# ==============================================================================
# Reusable Product-Agnostic SaaS Core Platform Context Reader
# Consumes Layer 0 (foundation/infra) + Control Plane (saascore/infra) outputs,
# enforces fail-closed per-site secret and Identity Platform tenant guards, and
# exports typed per-site / per-environment maps for downstream host apps.
# ==============================================================================
locals {
  effective_foundation_bucket = trimspace(var.foundation_state_bucket) != "" ? trimspace(var.foundation_state_bucket) : trimspace(var.tfstate_bucket)
  effective_saascore_bucket   = trimspace(var.saascore_state_bucket) != "" ? trimspace(var.saascore_state_bucket) : trimspace(var.tfstate_bucket)
}

data "terraform_remote_state" "foundation" {
  count   = var.foundation_override == null ? 1 : 0
  backend = "gcs"

  config = {
    bucket = local.effective_foundation_bucket
    prefix = var.foundation_state_prefix
  }
}

data "terraform_remote_state" "saascore" {
  count   = var.require_saascore_state && var.saascore_override == null ? 1 : 0
  backend = "gcs"

  config = {
    bucket = local.effective_saascore_bucket
    prefix = var.saascore_state_prefix
  }
}

locals {
  # Normalize GCS remote_state dynamic objects into the exact map/list types of
  # var.foundation_override / var.saascore_override so Terraform conditionals always unify.
  foundation_from_state = var.foundation_override != null ? null : {
    project_id                         = data.terraform_remote_state.foundation[0].outputs.shared_foundation.project_id
    project_number                     = data.terraform_remote_state.foundation[0].outputs.shared_foundation.project_number
    region                             = data.terraform_remote_state.foundation[0].outputs.shared_foundation.region
    vpc_id                             = data.terraform_remote_state.foundation[0].outputs.shared_foundation.vpc_id
    vpc_name                           = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.vpc_name, "")
    direct_egress_subnet_id            = data.terraform_remote_state.foundation[0].outputs.shared_foundation.direct_egress_subnet_id
    direct_egress_subnet_name          = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.direct_egress_subnet_name, "")
    direct_egress_cidr                 = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.direct_egress_cidr, "10.20.0.0/22")
    cloud_sql_instance_name            = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.cloud_sql_instance_name, "")
    cloud_sql_connection_name          = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.cloud_sql_connection_name, "")
    cloud_sql_private_ip               = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.cloud_sql_private_ip, "")
    db_max_connections                 = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.db_max_connections, 0)
    preprovisioned_databases           = tolist(try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.preprovisioned_databases, []))
    wif_pool_name                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.wif_pool_name
    wif_provider_name                  = data.terraform_remote_state.foundation[0].outputs.shared_foundation.wif_provider_name
    wif_lowercase_repo_attributes      = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.wif_lowercase_repo_attributes, false)
    cloudscheduler_service_agent_email = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.cloudscheduler_service_agent_email, "")
    cloudrun_service_agent_email       = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.cloudrun_service_agent_email, "")
    alert_notification_channel_id      = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.alert_notification_channel_id, null)
    dockerhub_remote_repo              = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.dockerhub_remote_repo, null)
    nonprod_redis = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis, null) == null ? null : {
      mode                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis.mode
      host                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis.host
      port                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis.port
      client_secret_ids         = tomap(data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis.client_secret_ids)
      client_secret_version_ids = tolist(try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.nonprod_redis.client_secret_version_ids, []))
    }
    prod_redis = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis, null) == null ? null : {
      mode                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis.mode
      host                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis.host
      port                      = data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis.port
      client_secret_ids         = tomap(data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis.client_secret_ids)
      client_secret_version_ids = tolist(try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.prod_redis.client_secret_version_ids, []))
    }
    sdk_registry_refs = try(data.terraform_remote_state.foundation[0].outputs.shared_foundation.sdk_registry_refs, null)
  }

  foundation = var.foundation_override != null ? var.foundation_override : local.foundation_from_state

  active_tiers = distinct([for _, cfg in var.envs : cfg.tier])

  has_saascore_state     = var.require_saascore_state && var.saascore_override == null
  saascore_state_enabled = var.require_saascore_state || var.saascore_override != null

  raw_site_jwt_secrets = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.control_plane_secrets.jwt_secret_ids_by_site_and_tier[var.site_id], {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.control_plane_secrets.jwt_secret_ids_by_site_and_tier[var.site_id], {}))
      : {}
    )
  )
  raw_site_worker_secrets = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.control_plane_secrets.worker_secret_ids_by_site_and_tier[var.site_id], {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.control_plane_secrets.worker_secret_ids_by_site_and_tier[var.site_id], {}))
      : {}
    )
  )
  raw_saascore_service_urls = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.saascore_service_urls, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.saascore_service_urls, {}))
      : {}
    )
  )
  raw_saascore_ai_service_urls = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.saascore_ai_service_urls, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.saascore_ai_service_urls, {}))
      : {}
    )
  )
  raw_saascore_public_urls = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.saascore_public_urls, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.saascore_public_urls, {}))
      : {}
    )
  )
  raw_saascore_ai_public_urls = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.saascore_ai_public_urls, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.saascore_ai_public_urls, {}))
      : {}
    )
  )
  raw_saascore_jwks_urls = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.saascore_jwks_urls, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.saascore_jwks_urls, {}))
      : {}
    )
  )
  raw_identity_tenant_ids = (
    var.saascore_override != null
    ? tomap(try(var.saascore_override.identity_platform_tenant_ids, {}))
    : (
      local.has_saascore_state
      ? tomap(try(data.terraform_remote_state.saascore[0].outputs.identity_platform_tenant_ids, {}))
      : {}
    )
  )

  site_jwt_secrets = {
    for tier in local.active_tiers : tier => try(trimspace(local.raw_site_jwt_secrets[tier]), "")
    if try(trimspace(local.raw_site_jwt_secrets[tier]), "") != ""
  }

  site_worker_secrets = {
    for tier in local.active_tiers : tier => try(trimspace(local.raw_site_worker_secrets[tier]), "")
    if try(trimspace(local.raw_site_worker_secrets[tier]), "") != ""
  }

  saas_core_urls_by_env = {
    for env_key, cfg in var.envs : env_key => (
      trimspace(lookup(var.control_plane_url_by_env, env_key, "")) != ""
      ? trimspace(lookup(var.control_plane_url_by_env, env_key, ""))
      : (
        trimspace(cfg.saas_core_url) != ""
        ? trimspace(cfg.saas_core_url)
        : (
          try(trimspace(local.raw_saascore_public_urls[cfg.tier == "prod" ? "prod" : "staging"]), "") != ""
          ? try(trimspace(local.raw_saascore_public_urls[cfg.tier == "prod" ? "prod" : "staging"]), "")
          : try(trimspace(local.raw_saascore_service_urls[cfg.tier == "prod" ? "prod" : "staging"]), "")
        )
      )
    )
  }

  saas_ai_urls_by_env = {
    for env_key, cfg in var.envs : env_key => (
      trimspace(lookup(var.ai_gateway_url_by_env, env_key, "")) != ""
      ? trimspace(lookup(var.ai_gateway_url_by_env, env_key, ""))
      : (
        trimspace(cfg.saas_ai_url) != ""
        ? trimspace(cfg.saas_ai_url)
        : (
          try(trimspace(local.raw_saascore_ai_public_urls[cfg.tier == "prod" ? "prod" : "staging"]), "") != ""
          ? try(trimspace(local.raw_saascore_ai_public_urls[cfg.tier == "prod" ? "prod" : "staging"]), "")
          : try(trimspace(local.raw_saascore_ai_service_urls[cfg.tier == "prod" ? "prod" : "staging"]), "")
        )
      )
    )
  }

  jwks_urls_by_env = {
    for env_key, cfg in var.envs : env_key => (
      trimspace(lookup(var.jwks_url_by_env, env_key, "")) != ""
      ? trimspace(lookup(var.jwks_url_by_env, env_key, ""))
      : (
        trimspace(cfg.jwks_url) != ""
        ? trimspace(cfg.jwks_url)
        : (
          (
            trimspace(lookup(var.control_plane_url_by_env, env_key, "")) != ""
            || trimspace(cfg.saas_core_url) != ""
          )
          ? "${trimsuffix(local.saas_core_urls_by_env[env_key], "/")}/.well-known/jwks.json"
          : (
            try(trimspace(local.raw_saascore_jwks_urls[cfg.tier == "prod" ? "prod" : "staging"]), "") != ""
            ? try(trimspace(local.raw_saascore_jwks_urls[cfg.tier == "prod" ? "prod" : "staging"]), "")
            : (
              local.saas_core_urls_by_env[env_key] != ""
              ? "${trimsuffix(local.saas_core_urls_by_env[env_key], "/")}/.well-known/jwks.json"
              : ""
            )
          )
        )
      )
    )
  }

  override_url_env_keys = distinct(concat(
    keys(var.control_plane_url_by_env),
    keys(var.ai_gateway_url_by_env),
    keys(var.jwks_url_by_env),
  ))
  unknown_override_env_keys = sort([
    for env_key in local.override_url_env_keys : env_key
    if !contains(keys(var.envs), env_key)
  ])

  identity_tenant_ids_by_env = {
    for env_key, _ in var.envs : env_key => (
      try(trimspace(local.raw_identity_tenant_ids["${var.site_id}_${env_key == "production" ? "prod" : env_key}"]), "") != ""
      ? try(trimspace(local.raw_identity_tenant_ids["${var.site_id}_${env_key == "production" ? "prod" : env_key}"]), "")
      : try(trimspace(local.raw_identity_tenant_ids["${var.site_id}_${env_key}"]), "")
    )
  }

  resolved_firebase_project_id = (
    trimspace(var.firebase_project_id) != ""
    ? trimspace(var.firebase_project_id)
    : (local.saascore_state_enabled ? local.foundation.project_id : "")
  )

  notification_channel_ids = (
    try(trimspace(local.foundation.alert_notification_channel_id), "") != ""
    ? [try(trimspace(local.foundation.alert_notification_channel_id), "")]
    : []
  )
}

resource "terraform_data" "context_guard" {
  lifecycle {
    precondition {
      condition     = var.foundation_override != null || local.effective_foundation_bucket != ""
      error_message = "tfstate_bucket (or foundation_state_bucket) must be non-empty when foundation_override is null."
    }
    precondition {
      condition     = !var.require_saascore_state || var.saascore_override != null || local.effective_saascore_bucket != ""
      error_message = "tfstate_bucket (or saascore_state_bucket) must be non-empty when require_saascore_state = true and saascore_override is null."
    }
    precondition {
      condition = !local.saascore_state_enabled || !var.require_jwt_secrets || alltrue([
        for tier in local.active_tiers :
        try(trimspace(local.site_jwt_secrets[tier]), "") != ""
      ])
      error_message = "SaaS Core remote state (saascore/infra) must export non-empty isolated JWT secret IDs for site '${var.site_id}' across all active tiers (${join(", ", local.active_tiers)}) when require_jwt_secrets = true. Apply SaaS Core deploy/terraform first or set require_jwt_secrets = false for ES256/JWKS mode."
    }
    precondition {
      condition = !local.saascore_state_enabled || !var.require_worker_secrets || alltrue([
        for tier in local.active_tiers :
        try(trimspace(local.site_worker_secrets[tier]), "") != ""
      ])
      error_message = "SaaS Core remote state (saascore/infra) must export non-empty isolated worker secret IDs for site '${var.site_id}' across all active tiers (${join(", ", local.active_tiers)}) when require_worker_secrets = true. Apply SaaS Core deploy/terraform first or set require_worker_secrets = false."
    }
    precondition {
      condition     = length(local.unknown_override_env_keys) == 0
      error_message = "All keys in control_plane_url_by_env, ai_gateway_url_by_env, and jwks_url_by_env must exist in var.envs (${join(", ", sort(keys(var.envs)))}); unknown env keys: ${join(", ", local.unknown_override_env_keys)}."
    }
    precondition {
      condition = alltrue([
        for env_key in keys(var.envs) :
        local.saas_core_urls_by_env[env_key] != "" && local.jwks_urls_by_env[env_key] != "" && (!var.require_ai_gateway_url || local.saas_ai_urls_by_env[env_key] != "")
      ])
      error_message = "SaaS Core remote state (or explicit control_plane_url_by_env / ai_gateway_url_by_env / envs overrides) must provide non-empty Control Plane and JWKS URLs (plus AI Gateway URLs when require_ai_gateway_url = true) for every active environment."
    }
    precondition {
      condition = !local.saascore_state_enabled || !var.require_identity_tenant || alltrue([
        for env_key in keys(var.envs) : local.identity_tenant_ids_by_env[env_key] != ""
      ])
      error_message = "SaaS Core remote state (saascore/infra) must export non-empty identity_platform_tenant_ids[\"${var.site_id}_<env>\"] for every active environment (${join(", ", sort(keys(var.envs)))}). Register the site in sites.yaml and apply SaaS Core deploy/terraform first, or set require_identity_tenant = false."
    }
  }
}
