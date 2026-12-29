# ==============================================================================
# Cloud Scheduler Service Accounts, OIDC Cron Jobs & Auto-Scaling Schedules
# ==============================================================================
locals {
  scheduler_service_accounts_raw = {
    for env_key, _ in local.normalized_envs : env_key => {
      override = try(trimspace(var.scheduler_sa_account_id_by_env[env_key]), "")
      raw_auto = lower(replace("${var.app_name}-scheduler-${env_key}-sa", "_", "-"))
    }
  }

  scheduler_service_accounts = {
    for env_key, item in local.scheduler_service_accounts_raw : env_key => {
      account_id = item.override != "" ? item.override : (
        length(item.raw_auto) <= 30
        ? item.raw_auto
        : "${replace(substr(item.raw_auto, 0, 23), "/-+$/", "")}-${substr(md5(item.raw_auto), 0, 6)}"
      )
    }
  }

  cloudscheduler_service_agent_email = (
    var.foundation.cloudscheduler_service_agent_email != null && trimspace(var.foundation.cloudscheduler_service_agent_email) != ""
    ? trimspace(var.foundation.cloudscheduler_service_agent_email)
    : "service-${var.foundation.project_number}@gcp-sa-cloudscheduler.iam.gserviceaccount.com"
  )

  scheduler_env_jobs = {
    for pair in flatten([
      for env_key, _ in local.normalized_envs : [
        for cron_key, cron_cfg in var.cron_jobs : {
          id             = "${env_key}-${cron_key}"
          env_key        = env_key
          svc_matrix_key = "${env_key}-${cron_cfg.service_key}"
          name = (
            try(trimspace(cron_cfg.name_by_env[env_key]), "") != ""
            ? trimspace(cron_cfg.name_by_env[env_key])
            : lower(replace("${var.app_name}-${env_key}-${cron_cfg.suffix}", "_", "-"))
          )
          use_deterministic_audience = try(trimspace(local.all_service_configs["${env_key}-${cron_cfg.service_key}"].cfg.inject_scheduler_audience_env_name), "") != ""
          cfg                        = cron_cfg
        }
        if length(cron_cfg.envs) == 0 || contains(cron_cfg.envs, env_key)
      ]
    ]) : pair.id => pair
  }

  scheduler_invoker_targets = {
    for svc_matrix_key in distinct([
      for j in values(local.scheduler_env_jobs) : j.svc_matrix_key
      if contains(keys(local.all_service_configs), j.svc_matrix_key)
    ]) :
    svc_matrix_key => {
      env_key        = local.all_service_configs[svc_matrix_key].env_key
      svc_matrix_key = svc_matrix_key
    }
  }

  scaling_env_keys = toset([
    for s in values(var.scaling_schedules) : s.env_key
    if contains(keys(local.normalized_envs), s.env_key)
  ])

  scaling_target_services = {
    for svc_matrix_key in distinct([
      for s in values(var.scaling_schedules) : "${s.env_key}-${s.service_key}"
      if contains(keys(local.all_service_configs), "${s.env_key}-${s.service_key}")
    ]) :
    svc_matrix_key => {
      env_key        = local.all_service_configs[svc_matrix_key].env_key
      svc_matrix_key = svc_matrix_key
    }
  }

  scaling_target_workload_sas = {
    for sa_matrix_key in distinct([
      for s in values(var.scaling_schedules) :
      local.all_service_configs["${s.env_key}-${s.service_key}"].sa_matrix_key
      if contains(keys(local.all_service_configs), "${s.env_key}-${s.service_key}")
    ]) :
    sa_matrix_key => {
      env_key       = local.env_service_accounts[sa_matrix_key].env_key
      sa_matrix_key = sa_matrix_key
    }
    if contains(keys(local.env_service_accounts), sa_matrix_key)
  }
}

resource "google_service_account" "scheduler_sa" {
  for_each     = local.has_scheduler_workloads ? local.scheduler_service_accounts : {}
  project      = local.project_id
  account_id   = each.value.account_id
  display_name = "${upper(var.app_name)} Cloud Scheduler (${upper(each.key)}) OIDC Caller"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", each.value.account_id))
      error_message = "Scheduler service account account_id '${each.value.account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

resource "google_cloud_run_v2_service_iam_member" "scheduler_run_invoker" {
  for_each = local.scheduler_invoker_targets
  project  = local.all_service_refs[each.value.svc_matrix_key].project
  location = local.all_service_refs[each.value.svc_matrix_key].location
  name     = local.all_service_refs[each.value.svc_matrix_key].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.scheduler_sa[each.value.env_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

resource "google_cloud_run_v2_service_iam_member" "scheduler_scaler_developer" {
  for_each = local.scaling_target_services
  project  = local.all_service_refs[each.value.svc_matrix_key].project
  location = local.all_service_refs[each.value.svc_matrix_key].location
  name     = local.all_service_refs[each.value.svc_matrix_key].name
  role     = "roles/run.developer"
  member   = "serviceAccount:${google_service_account.scheduler_sa[each.value.env_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

# Cloud Run v2 PATCH requires iam.serviceAccounts.actAs on the target service's runtime SA
resource "google_service_account_iam_member" "scheduler_act_as_workload" {
  for_each           = local.scaling_target_workload_sas
  service_account_id = google_service_account.workload_sa[each.value.sa_matrix_key].name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.scheduler_sa[each.value.env_key].email}"

  depends_on = [terraform_data.db_connection_budget]
}

resource "google_service_account_iam_member" "scheduler_token_creator" {
  for_each           = local.scaling_env_keys
  service_account_id = google_service_account.scheduler_sa[each.value].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${local.cloudscheduler_service_agent_email}"
}

resource "google_cloud_scheduler_job" "cron_jobs" {
  for_each         = local.scheduler_env_jobs
  project          = local.project_id
  name             = each.value.name
  region           = local.region
  description      = each.value.cfg.description
  schedule         = each.value.cfg.schedule
  time_zone        = each.value.cfg.time_zone
  attempt_deadline = each.value.cfg.attempt_deadline

  retry_config {
    retry_count = each.value.cfg.retry_count
  }

  http_target {
    http_method = each.value.cfg.http_method
    uri = "${(
      each.value.use_deterministic_audience
      ? local.service_deterministic_urls[each.value.svc_matrix_key]
      : local.all_service_refs[each.value.svc_matrix_key].uri
    )}${each.value.cfg.uri_path}"
    headers = length(each.value.cfg.headers) > 0 ? each.value.cfg.headers : null

    oidc_token {
      service_account_email = google_service_account.scheduler_sa[each.value.env_key].email
      audience = (
        each.value.use_deterministic_audience
        ? local.service_deterministic_urls[each.value.svc_matrix_key]
        : local.all_service_refs[each.value.svc_matrix_key].uri
      )
    }
  }

  depends_on = [
    terraform_data.db_connection_budget,
    google_cloud_run_v2_service_iam_member.scheduler_run_invoker,
  ]
}

resource "google_cloud_scheduler_job" "scaling_schedules" {
  for_each    = var.scaling_schedules
  project     = local.project_id
  name        = lower(replace(trimspace(each.value.name), "_", "-"))
  description = each.value.description
  region      = local.region
  schedule    = each.value.schedule
  time_zone   = each.value.time_zone

  http_target {
    http_method = "PATCH"
    uri         = "https://run.googleapis.com/v2/projects/${local.project_id}/locations/${local.region}/services/${local.all_service_refs["${each.value.env_key}-${each.value.service_key}"].name}?updateMask=template.scaling.minInstanceCount,template.scaling.maxInstanceCount"

    headers = {
      "Content-Type" = "application/json"
    }

    body = base64encode(jsonencode({
      template = {
        scaling = {
          minInstanceCount = each.value.min_instances
          maxInstanceCount = each.value.max_instances
        }
      }
    }))

    oauth_token {
      service_account_email = google_service_account.scheduler_sa[each.value.env_key].email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  lifecycle {
    precondition {
      condition = (
        each.value.min_instances >= 0
        && each.value.min_instances <= each.value.max_instances
        && each.value.max_instances <= local.all_service_configs["${each.value.env_key}-${each.value.service_key}"].max_instances
      )
      error_message = "scaling_schedules[\"${each.key}\"] must satisfy 0 <= min_instances (${each.value.min_instances}) <= max_instances (${each.value.max_instances}) <= target service max_instances."
    }
  }

  depends_on = [
    terraform_data.db_connection_budget,
    google_cloud_run_v2_service_iam_member.scheduler_scaler_developer,
    google_service_account_iam_member.scheduler_act_as_workload,
    google_service_account_iam_member.scheduler_token_creator,
  ]
}
