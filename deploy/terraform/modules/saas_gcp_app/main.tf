locals {
  project_id     = var.foundation.project_id
  project_number = trimspace(var.foundation.project_number)
  region         = var.foundation.region
  has_cloud_sql  = var.foundation.cloud_sql_instance_name != null && trimspace(var.foundation.cloud_sql_instance_name) != ""

  domain_mapping_supported_regions = toset([
    "asia-east1",
    "asia-northeast1",
    "asia-southeast1",
    "europe-north1",
    "europe-west1",
    "europe-west4",
    "us-central1",
    "us-east1",
    "us-east4",
    "us-west1",
  ])

  raw_auto_deployer_sa_id = lower(replace("${var.app_name}-deployer-sa", "_", "-"))
  deployer_sa_account_id = trimspace(var.deployer_sa_account_id) != "" ? trimspace(var.deployer_sa_account_id) : (
    length(local.raw_auto_deployer_sa_id) <= 30
    ? local.raw_auto_deployer_sa_id
    : "${replace(substr(local.raw_auto_deployer_sa_id, 0, 23), "/-+$/", "")}-${substr(md5(local.raw_auto_deployer_sa_id), 0, 6)}"
  )

  raw_auto_ci_reader_sa_id = lower(replace("${var.app_name}-ci-reader-sa", "_", "-"))
  ci_reader_sa_account_id = trimspace(var.ci_reader_sa_account_id) != "" ? trimspace(var.ci_reader_sa_account_id) : (
    length(local.raw_auto_ci_reader_sa_id) <= 30
    ? local.raw_auto_ci_reader_sa_id
    : "${replace(substr(local.raw_auto_ci_reader_sa_id, 0, 23), "/-+$/", "")}-${substr(md5(local.raw_auto_ci_reader_sa_id), 0, 6)}"
  )

  site_jwt_env_name = "${upper(replace(var.site_id, "-", "_"))}_SAAS_JWT_SECRET"

  effective_control_plane_secrets = var.control_plane_secrets != null ? var.control_plane_secrets : (
    var.saas_context != null ? {
      jwt_secret_ids_by_tier    = var.saas_context.jwt_secret_ids_by_tier
      worker_secret_ids_by_tier = var.saas_context.worker_secret_ids_by_tier
    } : null
  )

  ar_repo_id = trimspace(var.artifact_registry_repo_id) != "" ? trimspace(var.artifact_registry_repo_id) : lower(replace("${var.app_name}-repo", "_", "-"))

  normalized_envs = {
    for env_key, cfg in var.environments : env_key => {
      tier = cfg.tier
      deployment_env = (
        cfg.deployment_env != null && trimspace(cfg.deployment_env) != ""
        ? trimspace(cfg.deployment_env)
        : (env_key == "prod" ? "production" : env_key)
      )
      site_env = (
        cfg.site_env != null && trimspace(cfg.site_env) != ""
        ? trimspace(cfg.site_env)
        : (
          cfg.deployment_env != null && trimspace(cfg.deployment_env) != ""
          ? trimspace(cfg.deployment_env)
          : (env_key == "prod" ? "production" : env_key)
        )
      )
      db_name         = trimspace(cfg.db_name)
      create_database = cfg.create_database
      db_user_prefix = (
        cfg.db_user_prefix != null && trimspace(cfg.db_user_prefix) != ""
        ? trimspace(cfg.db_user_prefix)
        : "${replace(var.app_name, "-", "_")}_${replace(env_key, "-", "_")}"
      )
      app_db_url_secret_id = (
        cfg.app_db_url_secret_id != null && trimspace(cfg.app_db_url_secret_id) != ""
        ? trimspace(cfg.app_db_url_secret_id)
        : "${upper(replace(var.app_name, "-", "_"))}_DATABASE_URL_${upper(replace(env_key, "-", "_"))}"
      )
      migrator_db_url_secret_id = (
        cfg.migrator_db_url_secret_id != null && trimspace(cfg.migrator_db_url_secret_id) != ""
        ? trimspace(cfg.migrator_db_url_secret_id)
        : "${upper(replace(var.app_name, "-", "_"))}_MIGRATOR_DATABASE_URL_${upper(replace(env_key, "-", "_"))}"
      )
      create_gcs_bucket = cfg.create_gcs_bucket
      gcs_bucket_name = (
        cfg.gcs_bucket_name != null && trimspace(cfg.gcs_bucket_name) != ""
        ? trimspace(cfg.gcs_bucket_name)
        : lower(replace("${var.app_name}-uploads-${env_key}", "_", "-"))
      )
      gcs_noncurrent_retention_days = cfg.gcs_noncurrent_retention_days
      extra_env                     = cfg.extra_env
    }
  }

  normalized_shared_dbs = {
    for db_key, cfg in var.shared_databases : db_key => {
      db_name = trimspace(cfg.db_name)
      db_user_prefix = (
        cfg.db_user_prefix != null && trimspace(cfg.db_user_prefix) != ""
        ? trimspace(cfg.db_user_prefix)
        : "${replace(var.app_name, "-", "_")}_${replace(db_key, "-", "_")}"
      )
      migrator_db_url_secret_id = (
        cfg.migrator_db_url_secret_id != null && trimspace(cfg.migrator_db_url_secret_id) != ""
        ? trimspace(cfg.migrator_db_url_secret_id)
        : "${upper(replace(var.app_name, "-", "_"))}_${upper(replace(db_key, "-", "_"))}_MIGRATOR_URL"
      )
      writer_db_url_secret_id = (
        cfg.writer_db_url_secret_id != null && trimspace(cfg.writer_db_url_secret_id) != ""
        ? trimspace(cfg.writer_db_url_secret_id)
        : "${upper(replace(var.app_name, "-", "_"))}_${upper(replace(db_key, "-", "_"))}_WRITER_URL"
      )
      reader_db_url_secret_id = (
        cfg.reader_db_url_secret_id != null && trimspace(cfg.reader_db_url_secret_id) != ""
        ? trimspace(cfg.reader_db_url_secret_id)
        : "${upper(replace(var.app_name, "-", "_"))}_${upper(replace(db_key, "-", "_"))}_READER_URL"
      )
      writer_env      = trimspace(cfg.writer_env)
      deletion_policy = cfg.deletion_policy
    }
  }

  cloud_sql_envs = local.has_cloud_sql ? local.normalized_envs : {}

  all_managed_db_names = concat(
    [for cfg in values(local.cloud_sql_envs) : cfg.db_name],
    [for cfg in values(local.normalized_shared_dbs) : cfg.db_name],
  )

  all_managed_db_user_prefixes = concat(
    [for cfg in values(local.cloud_sql_envs) : cfg.db_user_prefix],
    [for cfg in values(local.normalized_shared_dbs) : cfg.db_user_prefix],
  )

  all_managed_db_secret_ids = concat(
    flatten([
      for cfg in values(local.cloud_sql_envs) : [
        cfg.app_db_url_secret_id,
        cfg.migrator_db_url_secret_id,
      ]
    ]),
    flatten([
      for cfg in values(local.normalized_shared_dbs) : [
        cfg.migrator_db_url_secret_id,
        cfg.writer_db_url_secret_id,
        cfg.reader_db_url_secret_id,
      ]
    ]),
  )

  saas_jwks_env_by_env = {
    for env_key, _ in local.normalized_envs : env_key => (
      var.saas_context != null && try(trimspace(var.saas_context.jwks_urls[env_key]), "") != "" ? {
        SAAS_JWKS_URL = try(trimspace(var.saas_context.jwks_urls[env_key]), "")
      } : {}
    )
  }

  saas_env_vars_by_env = {
    for env_key, env_cfg in local.normalized_envs : env_key => (
      var.saas_context != null ? merge(
        {
          SAAS_SITE_ID           = var.site_id
          SAAS_SITE_ENV          = env_cfg.site_env
          DEPLOYMENT_ENV         = env_cfg.deployment_env
          SAAS_CORE_URL          = try(trimspace(var.saas_context.saas_core_urls_by_env[env_key]), "")
          SAAS_CONTROL_PLANE_URL = try(trimspace(var.saas_context.saas_core_urls_by_env[env_key]), "")
        },
        try(trimspace(var.saas_context.saas_ai_urls_by_env[env_key]), "") != "" ? {
          SAAS_AI_URL         = try(trimspace(var.saas_context.saas_ai_urls_by_env[env_key]), "")
          SAAS_AI_GATEWAY_URL = try(trimspace(var.saas_context.saas_ai_urls_by_env[env_key]), "")
        } : {},
        try(var.saas_context.firebase_project_id, null) == null ? {
          FIREBASE_PROJECT_ID = local.project_id
          } : (
          trimspace(var.saas_context.firebase_project_id) != "" ? {
            FIREBASE_PROJECT_ID = trimspace(var.saas_context.firebase_project_id)
          } : {}
        ),
        local.saas_jwks_env_by_env[env_key],
        try(trimspace(var.saas_context.identity_tenant_ids_by_env[env_key]), "") != "" ? {
          FIREBASE_TENANT_ID = try(trimspace(var.saas_context.identity_tenant_ids_by_env[env_key]), "")
        } : {},
      ) : {}
    )
  }

  saas_auth_secrets_by_env = {
    for env_key, env_cfg in local.normalized_envs : env_key => {
      jwt_secret_id    = try(trimspace(local.effective_control_plane_secrets.jwt_secret_ids_by_tier[env_cfg.tier]), "")
      worker_secret_id = try(trimspace(local.effective_control_plane_secrets.worker_secret_ids_by_tier[env_cfg.tier]), "")
    }
  }

  # Raw auto-generated workload SA IDs (normalized _ -> - and lowercased) before 30-char fallback
  env_service_accounts_raw = {
    for pair in flatten([
      for env_key, env_cfg in local.normalized_envs : [
        for sa_key, sa_cfg in var.service_accounts : {
          id       = "${env_key}-${sa_key}"
          env_key  = env_key
          sa_key   = sa_key
          tier     = env_cfg.tier
          override = try(trimspace(sa_cfg.account_id_by_env[env_key]), "")
          raw_auto = lower(replace(
            "${(sa_cfg.account_id_prefix != null && trimspace(sa_cfg.account_id_prefix) != "" ? trimspace(sa_cfg.account_id_prefix) : "${var.app_name}-${sa_key}")}-${env_key}-sa",
            "_",
            "-",
          ))
          cfg = sa_cfg
        }
      ]
    ]) : pair.id => pair
  }

  # Environments x Service Accounts matrix (preserves readable IDs <= 30 chars; deterministic hash suffix only > 30)
  env_service_accounts = {
    for id, item in local.env_service_accounts_raw : id => {
      id      = item.id
      env_key = item.env_key
      sa_key  = item.sa_key
      tier    = item.tier
      account_id = item.override != "" ? item.override : (
        length(item.raw_auto) <= 30
        ? item.raw_auto
        : "${replace(substr(item.raw_auto, 0, 23), "/-+$/", "")}-${substr(md5(item.raw_auto), 0, 6)}"
      )
      cfg = item.cfg
    }
  }

  # Environments x Internal Services matrix (provisioned first so var.services can inject sibling URIs)
  env_internal_services = {
    for pair in flatten([
      for env_key, env_cfg in local.normalized_envs : [
        for svc_key, svc_cfg in var.internal_services : {
          id            = "${env_key}-${svc_key}"
          env_key       = env_key
          svc_key       = svc_key
          sa_matrix_key = "${env_key}-${svc_cfg.service_account_key}"
          name = (
            try(trimspace(svc_cfg.name_by_env[env_key]), "") != ""
            ? trimspace(svc_cfg.name_by_env[env_key])
            : lower(replace(
              "${(svc_cfg.name_prefix != null && trimspace(svc_cfg.name_prefix) != "" ? trimspace(svc_cfg.name_prefix) : "${var.app_name}-${svc_key}")}-${env_key}",
              "_",
              "-",
            ))
          )
          image               = try(trimspace(var.images[svc_cfg.image_key]), "") != "" ? trimspace(var.images[svc_cfg.image_key]) : try(trimspace(var.default_bootstrap_image), "")
          args                = concat(svc_cfg.args, lookup(svc_cfg.args_by_env, env_key, []))
          cpu                 = try(svc_cfg.cpu_by_env[env_key], null) != null ? svc_cfg.cpu_by_env[env_key] : svc_cfg.cpu
          memory              = try(svc_cfg.memory_by_env[env_key], null) != null ? svc_cfg.memory_by_env[env_key] : svc_cfg.memory
          cpu_idle            = try(svc_cfg.cpu_idle_by_env[env_key], null) != null ? svc_cfg.cpu_idle_by_env[env_key] : svc_cfg.cpu_idle
          concurrency         = try(svc_cfg.concurrency_by_env[env_key], null) != null ? svc_cfg.concurrency_by_env[env_key] : svc_cfg.concurrency
          timeout             = try(svc_cfg.timeout_by_env[env_key], null) != null ? svc_cfg.timeout_by_env[env_key] : svc_cfg.timeout
          enable_uptime_check = try(svc_cfg.enable_uptime_check_by_env[env_key], null) != null ? svc_cfg.enable_uptime_check_by_env[env_key] : svc_cfg.enable_uptime_check
          min_instances       = lookup(svc_cfg.min_instances_by_env, env_key, 0)
          max_instances       = lookup(svc_cfg.max_instances_by_env, env_key, 2)
          domain              = try(trimspace(svc_cfg.domain_by_env[env_key]), "")
          saas_env_vars = merge(
            svc_cfg.inject_saas_env ? local.saas_env_vars_by_env[env_key] : {},
            svc_cfg.saas_auth == "jwks_and_worker" ? local.saas_jwks_env_by_env[env_key] : {},
          )
          shared_db_env_vars = merge([
            for db_key, att in svc_cfg.shared_db_attachments : merge(
              trimspace(att.read_only_env_name) != "" && contains(keys(local.normalized_shared_dbs), db_key) ? {
                (trimspace(att.read_only_env_name)) = env_key == local.normalized_shared_dbs[db_key].writer_env ? "false" : "true"
              } : {},
              trimspace(att.pool_env_var_name) != "" && att.pool_per_instance > 0 ? {
                (trimspace(att.pool_env_var_name)) = tostring(att.pool_per_instance)
              } : {},
            )
          ]...)
          effective_secret_env_vars = merge(
            svc_cfg.inject_app_db_url && trimspace(svc_cfg.app_db_url_env_name) != "" ? {
              (trimspace(svc_cfg.app_db_url_env_name)) = env_cfg.app_db_url_secret_id
            } : {},
            merge({}, [
              for db_key, att in svc_cfg.shared_db_attachments : {
                (trimspace(att.env_var_name)) = (
                  env_key == local.normalized_shared_dbs[db_key].writer_env
                  ? local.normalized_shared_dbs[db_key].writer_db_url_secret_id
                  : local.normalized_shared_dbs[db_key].reader_db_url_secret_id
                )
              }
              if trimspace(att.env_var_name) != "" && contains(keys(local.normalized_shared_dbs), db_key)
            ]...),
            contains(["jwt_only", "jwt_and_worker"], svc_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].jwt_secret_id != "" ? {
              (local.site_jwt_env_name) = local.saas_auth_secrets_by_env[env_key].jwt_secret_id
            } : {},
            contains(["worker_only", "jwt_and_worker", "jwks_and_worker"], svc_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].worker_secret_id != "" ? {
              (trimspace(svc_cfg.worker_secret_env_name)) = local.saas_auth_secrets_by_env[env_key].worker_secret_id
            } : {},
            svc_cfg.secret_env_vars,
            lookup(svc_cfg.secret_env_vars_by_env, env_key, {}),
          )
          env_cfg = env_cfg
          cfg     = svc_cfg
        }
      ]
    ]) : pair.id => pair
  }

  # Environments x Services matrix
  env_services = {
    for pair in flatten([
      for env_key, env_cfg in local.normalized_envs : [
        for svc_key, svc_cfg in var.services : {
          id            = "${env_key}-${svc_key}"
          env_key       = env_key
          svc_key       = svc_key
          sa_matrix_key = "${env_key}-${svc_cfg.service_account_key}"
          name = (
            try(trimspace(svc_cfg.name_by_env[env_key]), "") != ""
            ? trimspace(svc_cfg.name_by_env[env_key])
            : lower(replace(
              "${(svc_cfg.name_prefix != null && trimspace(svc_cfg.name_prefix) != "" ? trimspace(svc_cfg.name_prefix) : "${var.app_name}-${svc_key}")}-${env_key}",
              "_",
              "-",
            ))
          )
          image               = try(trimspace(var.images[svc_cfg.image_key]), "") != "" ? trimspace(var.images[svc_cfg.image_key]) : try(trimspace(var.default_bootstrap_image), "")
          args                = concat(svc_cfg.args, lookup(svc_cfg.args_by_env, env_key, []))
          cpu                 = try(svc_cfg.cpu_by_env[env_key], null) != null ? svc_cfg.cpu_by_env[env_key] : svc_cfg.cpu
          memory              = try(svc_cfg.memory_by_env[env_key], null) != null ? svc_cfg.memory_by_env[env_key] : svc_cfg.memory
          cpu_idle            = try(svc_cfg.cpu_idle_by_env[env_key], null) != null ? svc_cfg.cpu_idle_by_env[env_key] : svc_cfg.cpu_idle
          concurrency         = try(svc_cfg.concurrency_by_env[env_key], null) != null ? svc_cfg.concurrency_by_env[env_key] : svc_cfg.concurrency
          timeout             = try(svc_cfg.timeout_by_env[env_key], null) != null ? svc_cfg.timeout_by_env[env_key] : svc_cfg.timeout
          enable_uptime_check = try(svc_cfg.enable_uptime_check_by_env[env_key], null) != null ? svc_cfg.enable_uptime_check_by_env[env_key] : svc_cfg.enable_uptime_check
          min_instances       = lookup(svc_cfg.min_instances_by_env, env_key, 0)
          max_instances       = lookup(svc_cfg.max_instances_by_env, env_key, 2)
          domain              = try(trimspace(svc_cfg.domain_by_env[env_key]), "")
          saas_env_vars = merge(
            svc_cfg.inject_saas_env ? local.saas_env_vars_by_env[env_key] : {},
            svc_cfg.saas_auth == "jwks_and_worker" ? local.saas_jwks_env_by_env[env_key] : {},
          )
          shared_db_env_vars = merge([
            for db_key, att in svc_cfg.shared_db_attachments : merge(
              trimspace(att.read_only_env_name) != "" && contains(keys(local.normalized_shared_dbs), db_key) ? {
                (trimspace(att.read_only_env_name)) = env_key == local.normalized_shared_dbs[db_key].writer_env ? "false" : "true"
              } : {},
              trimspace(att.pool_env_var_name) != "" && att.pool_per_instance > 0 ? {
                (trimspace(att.pool_env_var_name)) = tostring(att.pool_per_instance)
              } : {},
            )
          ]...)
          effective_secret_env_vars = merge(
            svc_cfg.inject_app_db_url && trimspace(svc_cfg.app_db_url_env_name) != "" ? {
              (trimspace(svc_cfg.app_db_url_env_name)) = env_cfg.app_db_url_secret_id
            } : {},
            merge({}, [
              for db_key, att in svc_cfg.shared_db_attachments : {
                (trimspace(att.env_var_name)) = (
                  env_key == local.normalized_shared_dbs[db_key].writer_env
                  ? local.normalized_shared_dbs[db_key].writer_db_url_secret_id
                  : local.normalized_shared_dbs[db_key].reader_db_url_secret_id
                )
              }
              if trimspace(att.env_var_name) != "" && contains(keys(local.normalized_shared_dbs), db_key)
            ]...),
            contains(["jwt_only", "jwt_and_worker"], svc_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].jwt_secret_id != "" ? {
              (local.site_jwt_env_name) = local.saas_auth_secrets_by_env[env_key].jwt_secret_id
            } : {},
            contains(["worker_only", "jwt_and_worker", "jwks_and_worker"], svc_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].worker_secret_id != "" ? {
              (trimspace(svc_cfg.worker_secret_env_name)) = local.saas_auth_secrets_by_env[env_key].worker_secret_id
            } : {},
            svc_cfg.secret_env_vars,
            lookup(svc_cfg.secret_env_vars_by_env, env_key, {}),
          )
          env_cfg = env_cfg
          cfg     = svc_cfg
        }
      ]
    ]) : pair.id => pair
  }

  overlapping_service_keys = setintersection(toset(keys(var.internal_services)), toset(keys(var.services)))
  all_service_keys         = setunion(toset(keys(var.internal_services)), toset(keys(var.services)))
  all_service_configs      = merge(local.env_internal_services, local.env_services)

  service_deterministic_urls = {
    for svc_id, item in local.all_service_configs :
    svc_id => "https://${item.name}-${local.project_number}.${local.region}.run.app"
  }

  service_db_env_var_names = {
    for svc_id, item in local.all_service_configs : svc_id => concat(
      item.cfg.inject_app_db_url ? [trimspace(item.cfg.app_db_url_env_name)] : [],
      item.cfg.db_pool_per_instance > 0 ? ["DB_POOL_MAX_CONNECTIONS"] : [],
      flatten([
        for _, att in item.cfg.shared_db_attachments : concat(
          [trimspace(att.env_var_name)],
          trimspace(att.read_only_env_name) != "" ? [trimspace(att.read_only_env_name)] : [],
          trimspace(att.pool_env_var_name) != "" ? [trimspace(att.pool_env_var_name)] : [],
        )
      ]),
    )
  }

  service_non_db_env_var_names = {
    for svc_id, item in local.all_service_configs : svc_id => concat(
      keys(item.saas_env_vars),
      keys(item.env_cfg.extra_env),
      keys(item.cfg.env_vars),
      keys(lookup(item.cfg.env_vars_by_env, item.env_key, {})),
      keys(try(item.cfg.internal_service_url_env_vars, {})),
      trimspace(item.cfg.inject_scheduler_sa_env_name) != "" && local.has_scheduler_workloads ? [trimspace(item.cfg.inject_scheduler_sa_env_name)] : [],
      trimspace(item.cfg.inject_scheduler_audience_env_name) != "" && local.has_scheduler_workloads ? [trimspace(item.cfg.inject_scheduler_audience_env_name)] : [],
      contains(["jwt_only", "jwt_and_worker"], item.cfg.saas_auth) && local.saas_auth_secrets_by_env[item.env_key].jwt_secret_id != "" ? [local.site_jwt_env_name] : [],
      contains(["worker_only", "jwt_and_worker", "jwks_and_worker"], item.cfg.saas_auth) && local.saas_auth_secrets_by_env[item.env_key].worker_secret_id != "" ? [trimspace(item.cfg.worker_secret_env_name)] : [],
      keys(item.cfg.secret_env_vars),
      keys(lookup(item.cfg.secret_env_vars_by_env, item.env_key, {})),
    )
  }

  # Environments x Jobs matrix
  env_jobs = {
    for pair in flatten([
      for env_key, env_cfg in local.normalized_envs : [
        for job_key, job_cfg in var.jobs : {
          id            = "${env_key}-${job_key}"
          env_key       = env_key
          job_key       = job_key
          sa_matrix_key = "${env_key}-${job_cfg.service_account_key}"
          name = (
            try(trimspace(job_cfg.name_by_env[env_key]), "") != ""
            ? trimspace(job_cfg.name_by_env[env_key])
            : lower(replace(
              "${(job_cfg.name_prefix != null && trimspace(job_cfg.name_prefix) != "" ? trimspace(job_cfg.name_prefix) : "${var.app_name}-${job_key}")}-${env_key}",
              "_",
              "-",
            ))
          )
          image = try(trimspace(var.images[job_cfg.image_key]), "") != "" ? trimspace(var.images[job_cfg.image_key]) : try(trimspace(var.default_bootstrap_image), "")
          args = concat(
            job_cfg.args,
            lookup(job_cfg.args_by_env, env_key, []),
            job_cfg.inject_lockdown_role_arg ? ["--lockdown-role", "${env_cfg.db_user_prefix}_app"] : [],
          )
          saas_env_vars = merge(
            job_cfg.inject_saas_env ? local.saas_env_vars_by_env[env_key] : {},
            job_cfg.saas_auth == "jwks_and_worker" ? local.saas_jwks_env_by_env[env_key] : {},
          )
          effective_secret_env_vars = merge(
            job_cfg.inject_migrator_db_url ? { (job_cfg.migrator_db_url_env_name) = env_cfg.migrator_db_url_secret_id } : {},
            job_cfg.inject_app_db_url ? { (job_cfg.app_db_url_env_name) = env_cfg.app_db_url_secret_id } : {},
            contains(["jwt_only", "jwt_and_worker"], job_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].jwt_secret_id != "" ? {
              (local.site_jwt_env_name) = local.saas_auth_secrets_by_env[env_key].jwt_secret_id
            } : {},
            contains(["worker_only", "jwt_and_worker", "jwks_and_worker"], job_cfg.saas_auth) && local.saas_auth_secrets_by_env[env_key].worker_secret_id != "" ? {
              (trimspace(job_cfg.worker_secret_env_name)) = local.saas_auth_secrets_by_env[env_key].worker_secret_id
            } : {},
            job_cfg.secret_env_vars,
            lookup(job_cfg.secret_env_vars_by_env, env_key, {}),
          )
          env_cfg = env_cfg
          cfg     = job_cfg
        }
      ]
    ]) : pair.id => pair
  }

  has_scheduler_workloads = length(var.cron_jobs) > 0 || length(var.scaling_schedules) > 0

  scale_to_zero_scheduled_services = toset([
    for s in values(var.scaling_schedules) : "${s.env_key}-${s.service_key}"
    if s.min_instances == 0
  ])

  uptime_check_service_configs = {
    for k, item in local.all_service_configs : k => item
    if item.cfg.public_invoker && (
      item.enable_uptime_check != null
      ? item.enable_uptime_check
      : (
        item.cpu_idle
        || (item.min_instances > 0 && !contains(local.scale_to_zero_scheduled_services, k))
      )
    )
  }

  normalized_shared_jobs = {
    for job_key, job_cfg in var.shared_jobs : job_key => {
      id   = job_key
      name = lower(replace(trimspace(job_cfg.name), "_", "-"))
      service_account_id = trimspace(job_cfg.service_account_id) != "" ? trimspace(job_cfg.service_account_id) : (
        length(lower(replace("${var.app_name}-${job_key}-sa", "_", "-"))) <= 30
        ? lower(replace("${var.app_name}-${job_key}-sa", "_", "-"))
        : "${replace(substr(lower(replace("${var.app_name}-${job_key}-sa", "_", "-")), 0, 23), "/-+$/", "")}-${substr(md5(lower(replace("${var.app_name}-${job_key}-sa", "_", "-"))), 0, 6)}"
      )
      image = try(trimspace(var.images[job_cfg.image_key]), "") != "" ? trimspace(var.images[job_cfg.image_key]) : try(trimspace(var.default_bootstrap_image), "")
      emitted_db_env_var_names = concat(
        trimspace(job_cfg.shared_db_key) != "" ? [trimspace(job_cfg.shared_db_env_var_name)] : [],
        job_cfg.db_pool_per_task > 0 && trimspace(job_cfg.pool_env_var_name) != "" ? [trimspace(job_cfg.pool_env_var_name)] : [],
      )
      effective_secret_env_vars = merge(
        trimspace(job_cfg.shared_db_key) != "" && trimspace(job_cfg.shared_db_env_var_name) != "" && contains(keys(local.normalized_shared_dbs), trimspace(job_cfg.shared_db_key)) ? {
          (trimspace(job_cfg.shared_db_env_var_name)) = (
            trimspace(job_cfg.shared_db_role) == "migrator"
            ? local.normalized_shared_dbs[trimspace(job_cfg.shared_db_key)].migrator_db_url_secret_id
            : (
              trimspace(job_cfg.shared_db_role) == "writer"
              ? local.normalized_shared_dbs[trimspace(job_cfg.shared_db_key)].writer_db_url_secret_id
              : local.normalized_shared_dbs[trimspace(job_cfg.shared_db_key)].reader_db_url_secret_id
            )
          )
        } : {},
        job_cfg.secret_env_vars,
      )
      cfg = job_cfg
    }
  }

  total_service_db_connections = sum(concat([0], [
    for item in values(local.all_service_configs) :
    item.max_instances * (
      item.cfg.db_pool_per_instance + sum(concat([0], [
        for att in values(item.cfg.shared_db_attachments) : att.pool_per_instance
      ]))
    )
  ]))

  # Cloud Run v2 Jobs treat parallelism = 0 as unbounded concurrency (up to task_count).
  total_job_db_connections = sum(concat([0], [
    for item in values(local.env_jobs) : (
      item.cfg.db_pool_per_task > 0
      ? (item.cfg.parallelism > 0 ? min(item.cfg.task_count, item.cfg.parallelism) : item.cfg.task_count) * item.cfg.db_pool_per_task
      : 0
    )
    ])) + sum(concat([0], [
    for item in values(local.normalized_shared_jobs) : (
      item.cfg.db_pool_per_task > 0
      ? (item.cfg.parallelism > 0 ? min(item.cfg.task_count, item.cfg.parallelism) : item.cfg.task_count) * item.cfg.db_pool_per_task
      : 0
    )
  ]))

  total_db_connections_required = local.total_service_db_connections + local.total_job_db_connections
}

# ==============================================================================
# 1. Hard PostgreSQL Connection Budget & Referential Integrity Preconditions
# ==============================================================================
resource "terraform_data" "db_connection_budget" {
  lifecycle {
    precondition {
      condition     = length(local.overlapping_service_keys) == 0
      error_message = "Keys in internal_services and services must be disjoint; found overlapping keys: ${join(", ", sort(tolist(local.overlapping_service_keys)))}."
    }
    precondition {
      condition = alltrue([
        for item in values(local.all_service_configs) :
        !item.cfg.inject_app_db_url || item.cfg.db_pool_per_instance > 0
      ])
      error_message = "Every service or internal_service with inject_app_db_url = true must declare a positive db_pool_per_instance > 0 so PostgreSQL connection budgets fail closed."
    }
    precondition {
      condition = alltrue([
        for item in values(local.all_service_configs) :
        item.min_instances >= 0 && item.max_instances >= 1 && item.min_instances <= item.max_instances && item.cfg.db_pool_per_instance >= 0
      ])
      error_message = "All services and internal_services must satisfy min_instances >= 0, max_instances >= 1, min_instances <= max_instances, and db_pool_per_instance >= 0."
    }
    precondition {
      condition = alltrue([
        for item in values(local.env_jobs) :
        item.cfg.db_pool_per_task >= 0 && item.cfg.task_count >= 1 && item.cfg.parallelism >= 0
      ])
      error_message = "All jobs must satisfy db_pool_per_task >= 0, task_count >= 1, and parallelism >= 0."
    }
    precondition {
      condition     = local.has_cloud_sql ? var.db_connection_limit > 0 : var.db_connection_limit == 0
      error_message = "db_connection_limit must be > 0 when foundation provisions Cloud SQL, and 0 when foundation has enable_cloud_sql = false."
    }
    precondition {
      condition     = !local.has_cloud_sql || (var.foundation.cloud_sql_private_ip != null && trimspace(var.foundation.cloud_sql_private_ip) != "")
      error_message = "foundation.cloud_sql_private_ip must be non-empty when foundation.cloud_sql_instance_name is set."
    }
    precondition {
      condition = local.has_cloud_sql || (
        length(var.shared_databases) == 0
        && alltrue([for item in values(local.all_service_configs) : !item.cfg.inject_app_db_url && length(item.cfg.shared_db_attachments) == 0])
        && alltrue([for item in values(local.env_jobs) : !item.cfg.inject_app_db_url && !item.cfg.inject_migrator_db_url && !item.cfg.inject_lockdown_role_arg])
        && alltrue([for sa in values(local.env_service_accounts) : !sa.cfg.grant_app_db_secret && !sa.cfg.grant_migrator_db_secret])
      )
      error_message = "Cloud SQL injection (inject_app_db_url, inject_migrator_db_url, inject_lockdown_role_arg, grant_*_db_secret, shared_databases) requires foundation.cloud_sql_instance_name to be non-empty (set enable_cloud_sql = true on saas_gcp_foundation or mount an external DATABASE_URL secret via saas_gcp_secrets)."
    }
    precondition {
      condition     = local.total_db_connections_required <= var.db_connection_limit
      error_message = "Total PostgreSQL connections required across all services and jobs (${local.total_db_connections_required}) exceeds app db_connection_limit (${var.db_connection_limit})."
    }
    precondition {
      condition     = var.db_connection_limit <= coalesce(var.foundation.db_max_connections, 0)
      error_message = "App db_connection_limit (${var.db_connection_limit}) exceeds shared foundation db_max_connections (${coalesce(var.foundation.db_max_connections, 0)})."
    }
    precondition {
      condition = alltrue(concat(
        [for item in values(local.all_service_configs) : contains(keys(var.service_accounts), item.cfg.service_account_key)],
        [for item in values(local.env_jobs) : contains(keys(var.service_accounts), item.cfg.service_account_key)],
      ))
      error_message = "Every service, internal_service, and job service_account_key must reference a key defined in var.service_accounts."
    }
    precondition {
      condition = alltrue(concat(
        [for item in values(local.all_service_configs) : item.image != ""],
        [for item in values(local.env_jobs) : item.image != ""],
      ))
      error_message = "Every service, internal_service, and job must resolve to a non-empty container image via var.images[image_key] or var.default_bootstrap_image."
    }
    precondition {
      condition = alltrue(flatten(concat(
        [
          for item in values(local.all_service_configs) : [
            for sa_key in item.cfg.invoker_sa_keys : contains(keys(var.service_accounts), sa_key)
          ]
        ],
        [
          for item in values(local.env_jobs) : [
            for sa_key in item.cfg.invoker_sa_keys : contains(keys(var.service_accounts), sa_key)
          ]
        ],
      )))
      error_message = "Every entry in invoker_sa_keys across services, internal_services, and jobs must reference a key defined in var.service_accounts."
    }
    precondition {
      condition = alltrue(flatten([
        for _, svc_cfg in var.services : [
          for _, internal_key in svc_cfg.internal_service_url_env_vars : contains(keys(var.internal_services), internal_key)
        ]
      ]))
      error_message = "Every target value in services[*].internal_service_url_env_vars must reference a key defined in var.internal_services."
    }
    precondition {
      condition = alltrue(flatten(concat(
        [
          for item in values(local.all_service_configs) : [
            for vol in item.cfg.gcs_volumes :
            vol.use_env_bucket ? item.env_cfg.create_gcs_bucket : trimspace(vol.bucket) != ""
          ]
        ],
        [
          for item in values(local.env_jobs) : [
            for vol in item.cfg.gcs_volumes :
            vol.use_env_bucket ? item.env_cfg.create_gcs_bucket : trimspace(vol.bucket) != ""
          ]
        ],
        [
          for item in values(local.normalized_shared_jobs) : [
            for vol in item.cfg.gcs_volumes : trimspace(vol.bucket) != ""
          ]
        ],
      )))
      error_message = "Every gcs_volumes entry with use_env_bucket = true requires environments[env].create_gcs_bucket = true, and entries with use_env_bucket = false (or on shared_jobs) require a non-empty bucket."
    }
    precondition {
      condition = alltrue(flatten([
        for _, cron_cfg in var.cron_jobs : concat(
          [contains(local.all_service_keys, cron_cfg.service_key)],
          [for env_key in cron_cfg.envs : contains(keys(var.environments), env_key)],
        )
      ]))
      error_message = "Every cron_jobs[*].service_key must reference a defined service or internal_service, and every cron_jobs[*].envs entry must reference a defined environment."
    }
    precondition {
      condition = alltrue([
        for _, sched in var.scaling_schedules :
        contains(keys(var.environments), sched.env_key) && contains(local.all_service_keys, sched.service_key)
      ])
      error_message = "Every scaling_schedules entry must reference a defined env_key in var.environments and a defined service_key in services or internal_services."
    }
    precondition {
      condition = alltrue([
        for _, item in local.all_service_configs : (
          !(trimspace(item.cfg.inject_scheduler_audience_env_name) != "" && local.has_scheduler_workloads)
          || (
            can(regex("^[0-9]+$", local.project_number))
            && length("${item.name}-${local.project_number}") <= 63
            && trimspace(item.cfg.inject_scheduler_audience_env_name) != trimspace(item.cfg.inject_scheduler_sa_env_name)
            && !contains(keys(item.env_cfg.extra_env), trimspace(item.cfg.inject_scheduler_audience_env_name))
            && !contains(keys(item.cfg.env_vars), trimspace(item.cfg.inject_scheduler_audience_env_name))
            && !contains(keys(lookup(item.cfg.env_vars_by_env, item.env_key, {})), trimspace(item.cfg.inject_scheduler_audience_env_name))
            && !contains(keys(item.cfg.secret_env_vars), trimspace(item.cfg.inject_scheduler_audience_env_name))
            && !contains(keys(lookup(item.cfg.secret_env_vars_by_env, item.env_key, {})), trimspace(item.cfg.inject_scheduler_audience_env_name))
          )
        )
      ])
      error_message = "Services enabling inject_scheduler_audience_env_name with scheduler workloads require a numeric foundation.project_number, a deterministic Cloud Run DNS label ('<service_name>-<project_number>') <= 63 chars, and an env var name distinct from inject_scheduler_sa_env_name, env extra_env, explicit env_vars, and secret_env_vars."
    }
    precondition {
      condition = alltrue(flatten([
        for _, sa in local.env_service_accounts : [
          !sa.cfg.grant_control_plane_jwt_secret || local.saas_auth_secrets_by_env[sa.env_key].jwt_secret_id != "",
          !sa.cfg.grant_control_plane_worker_secret || local.saas_auth_secrets_by_env[sa.env_key].worker_secret_id != "",
        ]
      ]))
      error_message = "Service accounts enabling grant_control_plane_jwt_secret or grant_control_plane_worker_secret require var.control_plane_secrets or var.saas_context with non-empty matching tier entries."
    }
    precondition {
      condition     = var.saas_context == null || var.saas_context.site_id == var.site_id
      error_message = "var.saas_context.site_id must match var.site_id to prevent cross-site secret or tenant wiring."
    }
    precondition {
      condition = alltrue([
        for item in values(local.env_jobs) :
        !(item.cfg.inject_migrator_db_url && item.cfg.inject_app_db_url && item.cfg.migrator_db_url_env_name == item.cfg.app_db_url_env_name)
      ])
      error_message = "A job cannot set both inject_migrator_db_url = true and inject_app_db_url = true on the same env var name."
    }
    precondition {
      condition = alltrue([
        for item in concat(values(local.all_service_configs), values(local.env_jobs)) : (
          (!item.cfg.inject_saas_env || (
            var.saas_context != null
            && try(trimspace(var.saas_context.saas_core_urls_by_env[item.env_key]), "") != ""
          ))
          && (!contains(["jwt_only", "jwt_and_worker"], item.cfg.saas_auth) || local.saas_auth_secrets_by_env[item.env_key].jwt_secret_id != "")
          && (!contains(["worker_only", "jwt_and_worker", "jwks_and_worker"], item.cfg.saas_auth) || local.saas_auth_secrets_by_env[item.env_key].worker_secret_id != "")
          && (item.cfg.saas_auth != "jwks_and_worker" || (var.saas_context != null && try(trimspace(var.saas_context.jwks_urls[item.env_key]), "") != ""))
        )
      ])
      error_message = "Workloads enabling inject_saas_env require var.saas_context with non-empty Control Plane URLs for every active env, workloads enabling saas_auth require matching secret IDs, and saas_auth = 'jwks_and_worker' requires non-empty var.saas_context.jwks_urls and worker secret IDs."
    }
    precondition {
      condition = alltrue([
        for _, sdb in local.normalized_shared_dbs : contains(keys(local.normalized_envs), sdb.writer_env)
      ])
      error_message = "Every shared_databases[*].writer_env must reference an active environment key in var.environments."
    }
    precondition {
      condition = (
        alltrue([for n in local.all_managed_db_names : n != ""])
        && length(local.all_managed_db_names) == length(distinct(local.all_managed_db_names))
        && alltrue([for p in local.all_managed_db_user_prefixes : p != ""])
        && alltrue([for _, sdb in local.normalized_shared_dbs : can(regex("^[a-z][a-z0-9_]{1,53}$", sdb.db_user_prefix))])
        && length(local.all_managed_db_user_prefixes) == length(distinct(local.all_managed_db_user_prefixes))
        && length(local.all_managed_db_secret_ids) == length(distinct(local.all_managed_db_secret_ids))
      )
      error_message = "All normalized db_name, db_user_prefix (<=54 chars on shared_databases), and managed DB Secret Manager secret_id values must be non-empty and globally unique across environments and shared_databases."
    }
    precondition {
      condition = alltrue(flatten([
        for item in values(local.all_service_configs) : [
          for db_key, att in item.cfg.shared_db_attachments :
          contains(keys(local.normalized_shared_dbs), db_key)
          && trimspace(att.env_var_name) != ""
          && (att.read_only_env_name == "" || trimspace(att.read_only_env_name) != "")
          && (att.pool_env_var_name == "" || trimspace(att.pool_env_var_name) != "")
          && att.pool_per_instance > 0
        ]
      ]))
      error_message = "Every shared_db_attachments entry must reference a defined key in var.shared_databases, set non-empty env_var_name, and declare pool_per_instance > 0."
    }
    precondition {
      condition = alltrue([
        for svc_id, env_names in local.service_db_env_var_names : (
          alltrue([for env_name in env_names : env_name != ""])
          && length(env_names) == length(distinct(env_names))
          && length(setintersection(toset(env_names), toset(local.service_non_db_env_var_names[svc_id]))) == 0
        )
      ])
      error_message = "All DB URL, read-only, and pool env var names emitted per service (DATABASE_URL, DB_POOL_MAX_CONNECTIONS, and shared_db_attachments) must be non-empty, mutually distinct, and distinct from other env/secret vars."
    }
    precondition {
      condition = alltrue([
        for item in values(local.normalized_shared_jobs) : (
          item.image != ""
          && item.cfg.db_pool_per_task >= 0
          && item.cfg.task_count >= 1
          && item.cfg.parallelism >= 0
          && alltrue([for sa_key in item.cfg.invoker_sa_keys : contains(keys(var.service_accounts), sa_key)])
          && alltrue([for env_key in item.cfg.invoker_envs : contains(keys(local.normalized_envs), trimspace(env_key))])
          && (length(item.cfg.invoker_sa_keys) == 0 || length(item.cfg.invoker_envs) > 0)
          && length(item.emitted_db_env_var_names) == length(distinct(item.emitted_db_env_var_names))
          && length(setintersection(toset(item.emitted_db_env_var_names), toset(concat(keys(item.cfg.env_vars), keys(item.cfg.secret_env_vars))))) == 0
          && (
            trimspace(item.cfg.shared_db_key) == ""
            ? true
            : (
              contains(keys(local.normalized_shared_dbs), trimspace(item.cfg.shared_db_key))
              ? (
                item.cfg.db_pool_per_task > 0
                && trimspace(item.cfg.shared_db_env_var_name) != ""
                && (
                  !contains(["writer", "migrator"], trimspace(item.cfg.shared_db_role))
                  || alltrue([
                    for env_key in item.cfg.invoker_envs :
                    trimspace(env_key) == local.normalized_shared_dbs[trimspace(item.cfg.shared_db_key)].writer_env
                  ])
                )
              )
              : false
            )
          )
        )
      ])
      error_message = "Every shared_jobs entry must resolve a valid image, positive db_pool_per_task and non-empty shared_db_env_var_name when shared_db_key is set, non-empty invoker_envs restricted to writer_env for writer/migrator jobs when invoker_sa_keys is non-empty, and collision-free env var names."
    }
  }
}

resource "terraform_data" "external_secrets_ready" {
  input = var.external_secret_dependencies
}

# ==============================================================================
# 2. Application Docker Artifact Registry Repository
# ==============================================================================
resource "google_artifact_registry_repository" "app_repo" {
  project       = local.project_id
  location      = local.region
  repository_id = local.ar_repo_id
  description   = var.artifact_registry_description
  format        = "DOCKER"

  cleanup_policies {
    id     = "keep-recent-revisions"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  cleanup_policies {
    id     = "delete-older-revisions"
    action = "DELETE"
    condition {
      tag_state  = "ANY"
      older_than = "2592000s"
    }
  }
}

# ==============================================================================
# 3. Optional Per-Environment Private GCS Buckets (e.g. GCS FUSE Uploads)
# ==============================================================================
resource "google_storage_bucket" "env_bucket" {
  for_each = {
    for env_key, cfg in local.normalized_envs : env_key => cfg
    if cfg.create_gcs_bucket
  }

  project                     = local.project_id
  name                        = each.value.gcs_bucket_name
  location                    = local.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  dynamic "lifecycle_rule" {
    for_each = each.value.gcs_noncurrent_retention_days > 0 ? [each.value.gcs_noncurrent_retention_days] : []
    content {
      action {
        type = "Delete"
      }
      condition {
        days_since_noncurrent_time = lifecycle_rule.value
        with_state                 = "ARCHIVED"
      }
    }
  }
}
