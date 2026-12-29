locals {
  metric_prefix = replace(lower(var.app_name), "/[^a-z0-9_]/", "_")
  worker_fleet_metric_ids = {
    for k, _ in var.worker_fleets : k => "${local.metric_prefix}_${replace(lower(k), "/[^a-z0-9_]/", "_")}"
  }
  cron_service_metric_ids = {
    for k, _ in var.cron_services : k => "${local.metric_prefix}_${replace(lower(k), "/[^a-z0-9_]/", "_")}"
  }
  health_check_metric_ids = {
    for k, _ in var.health_check_alerts : k => "${local.metric_prefix}_${replace(lower(k), "/[^a-z0-9_]/", "_")}"
  }
  task_service_metric_ids = {
    for k, _ in var.task_services : k => "${local.metric_prefix}_${replace(lower(k), "/[^a-z0-9_]/", "_")}"
  }
  worker_display_names = {
    for k, v in var.worker_fleets : k => coalesce(v.display_name != null ? trimspace(v.display_name) : "", k)
  }
  task_display_names = {
    for k, v in var.task_services : k => coalesce(v.display_name != null ? trimspace(v.display_name) : "", k)
  }

  # Escape backslashes and double quotes for Cloud Logging / Monitoring filter literals.
  escaped_region = replace(replace(var.region, "\\", "\\\\"), "\"", "\\\"")
  escaped_worker_services = {
    for k, v in var.worker_fleets : k => replace(replace(v.service_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_worker_fleets = {
    for k, v in var.worker_fleets : k => replace(replace(v.fleet_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_cron_services = {
    for k, v in var.cron_services : k => replace(replace(v.service_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_hc_services = {
    for k, v in var.health_check_alerts : k => replace(replace(v.service_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_hc_check_clauses = {
    for k, v in var.health_check_alerts : k => [
      for ck in compact([for raw_ck in v.check_keys : raw_ck == null ? "" : trimspace(raw_ck)]) :
      "jsonPayload.check_key=\"${replace(replace(ck, "\\", "\\\\"), "\"", "\\\"")}\""
    ]
  }
  escaped_queue_names = {
    for k, v in var.cloud_tasks_queues : k => replace(replace(v.queue_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_task_services = {
    for k, v in var.task_services : k => replace(replace(v.service_name, "\\", "\\\\"), "\"", "\\\"")
  }
  escaped_task_job_type_clauses = {
    for k, v in var.task_services : k => [
      for jt in compact([for raw_jt in v.job_types : raw_jt == null ? "" : trimspace(raw_jt)]) :
      "jsonPayload.job_type=\"${replace(replace(jt, "\\", "\\\\"), "\"", "\\\"")}\""
    ]
  }
  task_job_result_filters = {
    for k, _ in var.task_services : k => (
      length(local.escaped_task_job_type_clauses[k]) > 0 ? (
        "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_task_services[k]}\" AND jsonPayload.event=\"saas.job.result\" AND (${join(" OR ", local.escaped_task_job_type_clauses[k])})"
        ) : (
        "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_task_services[k]}\" AND jsonPayload.event=\"saas.job.result\""
      )
    )
  }
}

# ==============================================================================
# Layer 1 Trait A: Managed Worker Fleet Capacity (`saas.worker.capacity`)
# Strictly low-cardinality: NO user_id / account_id / resource_id / worker_id labels.
# ==============================================================================
resource "google_logging_metric" "worker_active_units" {
  for_each        = var.worker_fleets
  project         = var.project_id
  name            = "${local.worker_fleet_metric_ids[each.key]}_active_units"
  description     = "Distribution of active managed units reported by saas.worker.capacity"
  filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[each.key]}\" AND jsonPayload.event=\"saas.worker.capacity\" AND jsonPayload.fleet=\"${local.escaped_worker_fleets[each.key]}\""
  value_extractor = "EXTRACT(jsonPayload.active_units)"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "DISTRIBUTION"
    unit        = "1"
  }

  bucket_options {
    exponential_buckets {
      num_finite_buckets = 20
      growth_factor      = 2.0
      scale              = 0.5
    }
  }
}

resource "google_logging_metric" "worker_expected_units" {
  for_each        = var.worker_fleets
  project         = var.project_id
  name            = "${local.worker_fleet_metric_ids[each.key]}_expected_units"
  description     = "Distribution of expected managed units reported by saas.worker.capacity"
  filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[each.key]}\" AND jsonPayload.event=\"saas.worker.capacity\" AND jsonPayload.fleet=\"${local.escaped_worker_fleets[each.key]}\""
  value_extractor = "EXTRACT(jsonPayload.expected_units)"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "DISTRIBUTION"
    unit        = "1"
  }

  bucket_options {
    exponential_buckets {
      num_finite_buckets = 20
      growth_factor      = 2.0
      scale              = 0.5
    }
  }
}

resource "google_logging_metric" "worker_zero_active" {
  for_each    = var.worker_fleets
  project     = var.project_id
  name        = "${local.worker_fleet_metric_ids[each.key]}_zero_active"
  description = "Count of unpaused saas.worker.capacity heartbeats reporting active_units = 0 while expected_units > 0"
  filter      = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[each.key]}\" AND jsonPayload.event=\"saas.worker.capacity\" AND jsonPayload.fleet=\"${local.escaped_worker_fleets[each.key]}\" AND jsonPayload.active_units=0 AND jsonPayload.expected_units>0 AND jsonPayload.paused=false"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "worker_unassigned_gap" {
  for_each    = var.worker_fleets
  project     = var.project_id
  name        = "${local.worker_fleet_metric_ids[each.key]}_unassigned_gap"
  description = "Count of unpaused saas.worker.capacity heartbeats reporting unassigned_units > 0"
  filter      = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[each.key]}\" AND jsonPayload.event=\"saas.worker.capacity\" AND jsonPayload.fleet=\"${local.escaped_worker_fleets[each.key]}\" AND jsonPayload.unassigned_units>0 AND jsonPayload.paused=false"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_logging_metric" "worker_errors" {
  for_each    = var.worker_fleets
  project     = var.project_id
  name        = "${local.worker_fleet_metric_ids[each.key]}_errors"
  description = "Count of ERROR or higher log entries emitted by the managed worker service"
  filter      = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[each.key]}\" AND severity>=ERROR"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"
  }
}

resource "google_monitoring_alert_policy" "worker_zero_active" {
  for_each              = var.worker_fleets
  project               = var.project_id
  display_name          = "[${var.app_name}] Zero Active Units While Worker Unpaused: ${local.worker_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.zero_active_severity

  conditions {
    display_name = "Worker fleet reported active_units=0 while unpaused and expected_units>0"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.worker_zero_active[each.key].name}\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.zero_active_threshold - 1

      aggregations {
        alignment_period     = each.value.zero_active_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

resource "google_monitoring_alert_policy" "worker_unassigned_gap" {
  for_each              = var.worker_fleets
  project               = var.project_id
  display_name          = "[${var.app_name}] Unassigned Worker Capacity Gap > 0: ${local.worker_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.gap_severity

  conditions {
    display_name = "Worker fleet reported unassigned_units > 0 while unpaused"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.worker_unassigned_gap[each.key].name}\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.gap_threshold - 1

      aggregations {
        alignment_period     = each.value.gap_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

resource "google_monitoring_alert_policy" "worker_errors" {
  for_each              = var.worker_fleets
  project               = var.project_id
  display_name          = "[${var.app_name}] Worker Errors / Failures: ${local.worker_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.error_severity

  conditions {
    display_name = "Worker service emitted ERROR or higher logs"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.worker_errors[each.key].name}\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.error_threshold - 1

      aggregations {
        alignment_period     = each.value.error_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

# ==============================================================================
# Layer 1 Trait B: Cron Throughput (`saas.cron.result`)
# ==============================================================================
resource "google_logging_metric" "cron_items_processed" {
  for_each        = var.cron_services
  project         = var.project_id
  name            = "${local.cron_service_metric_ids[each.key]}_cron_items"
  description     = "Distribution of items_processed reported by saas.cron.result"
  filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_cron_services[each.key]}\" AND jsonPayload.event=\"saas.cron.result\""
  value_extractor = "EXTRACT(jsonPayload.items_processed)"

  label_extractors = {
    cron_task = "EXTRACT(jsonPayload.cron_task)"
    status    = "EXTRACT(jsonPayload.status)"
  }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "DISTRIBUTION"
    unit        = "1"

    labels {
      key        = "cron_task"
      value_type = "STRING"
    }

    labels {
      key        = "status"
      value_type = "STRING"
    }
  }

  bucket_options {
    exponential_buckets {
      num_finite_buckets = 20
      growth_factor      = 2.0
      scale              = 0.5
    }
  }
}

# ==============================================================================
# Layer 1 Trait C: Exception-First Health Checks (`saas.health_check`)
# ==============================================================================
resource "google_logging_metric" "health_check_failures" {
  for_each    = var.health_check_alerts
  project     = var.project_id
  name        = "${local.health_check_metric_ids[each.key]}_hc_failures"
  description = "Count of degraded or failed saas.health_check events"
  filter = length(local.escaped_hc_check_clauses[each.key]) > 0 ? (
    "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_hc_services[each.key]}\" AND jsonPayload.event=\"saas.health_check\" AND (jsonPayload.outcome=\"degraded\" OR jsonPayload.outcome=\"failed\") AND (${join(" OR ", local.escaped_hc_check_clauses[each.key])})"
    ) : (
    "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_hc_services[each.key]}\" AND jsonPayload.event=\"saas.health_check\" AND (jsonPayload.outcome=\"degraded\" OR jsonPayload.outcome=\"failed\")"
  )

  # Intentionally omit reason_code to avoid high-cardinality metric billing;
  # inspect reason_code values via the X-Ray logsPanel instead.
  label_extractors = {
    check_key = "EXTRACT(jsonPayload.check_key)"
  }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key        = "check_key"
      value_type = "STRING"
    }
  }
}

resource "google_monitoring_alert_policy" "health_check_failure_burst" {
  for_each              = var.health_check_alerts
  project               = var.project_id
  display_name          = "[${var.app_name}] Health Check Failure Burst: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.key}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.severity

  conditions {
    display_name = "saas.health_check reported degraded/failed burst"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.health_check_failures[each.key].name}\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.failure_threshold - 1

      aggregations {
        alignment_period     = each.value.duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["metric.label.check_key"]
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

# ==============================================================================
# Layer 1 Trait D: Cloud Tasks Queue Depth Saturation
# ==============================================================================
resource "google_monitoring_alert_policy" "cloud_tasks_depth" {
  for_each              = var.cloud_tasks_queues
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud Tasks Queue Backlog: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.queue_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.severity

  conditions {
    display_name = "Cloud Tasks queue depth exceeded threshold"

    condition_threshold {
      filter          = "resource.type = \"cloud_tasks_queue\" AND resource.labels.queue_id = \"${local.escaped_queue_names[each.key]}\" AND resource.labels.location = \"${local.escaped_region}\" AND metric.type = \"cloudtasks.googleapis.com/queue/depth\""
      duration        = each.value.duration
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.depth_threshold

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

# ==============================================================================
# Layer 1 Trait E: Discrete Async/Background Job Executions (`saas.job.result`)
# Strictly low-cardinality: ONLY job_type and status labels (never execution_id,
# resource_id, tenant_id, trace_id, reason_code, error_code, retry_count, tags).
# ==============================================================================
resource "google_logging_metric" "job_executions" {
  for_each    = var.task_services
  project     = var.project_id
  name        = "${local.task_service_metric_ids[each.key]}_job_executions"
  description = "Count of discrete async/background job executions reported by saas.job.result"
  filter      = local.task_job_result_filters[each.key]

  label_extractors = {
    job_type = "EXTRACT(jsonPayload.job_type)"
    status   = "EXTRACT(jsonPayload.status)"
  }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key        = "job_type"
      value_type = "STRING"
    }

    labels {
      key        = "status"
      value_type = "STRING"
    }
  }
}

resource "google_logging_metric" "job_duration_ms" {
  for_each        = var.task_services
  project         = var.project_id
  name            = "${local.task_service_metric_ids[each.key]}_job_duration_ms"
  description     = "Distribution of execution duration_ms reported by saas.job.result"
  filter          = local.task_job_result_filters[each.key]
  value_extractor = "EXTRACT(jsonPayload.duration_ms)"

  label_extractors = {
    job_type = "EXTRACT(jsonPayload.job_type)"
    status   = "EXTRACT(jsonPayload.status)"
  }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "DISTRIBUTION"
    unit        = "ms"

    labels {
      key        = "job_type"
      value_type = "STRING"
    }

    labels {
      key        = "status"
      value_type = "STRING"
    }
  }

  bucket_options {
    exponential_buckets {
      num_finite_buckets = 16
      growth_factor      = 2.0
      scale              = 10.0
    }
  }
}

resource "google_logging_metric" "job_llm_invoked" {
  for_each    = { for k, v in var.task_services : k => v if v.track_llm_invocations }
  project     = var.project_id
  name        = "${local.task_service_metric_ids[each.key]}_job_llm_invoked"
  description = "Count of discrete job executions where llm_invoked=true reported by saas.job.result"
  filter      = "${local.task_job_result_filters[each.key]} AND jsonPayload.llm_invoked=true"

  label_extractors = {
    job_type = "EXTRACT(jsonPayload.job_type)"
  }

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
    unit        = "1"

    labels {
      key        = "job_type"
      value_type = "STRING"
    }
  }
}

resource "google_monitoring_alert_policy" "job_failure_burst" {
  for_each              = var.task_services
  project               = var.project_id
  display_name          = "[${var.app_name}] Job Execution Failure Burst: ${local.task_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.error_severity

  conditions {
    display_name = "saas.job.result reported error status burst"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.job_executions[each.key].name}\" AND metric.label.status = \"error\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.error_threshold - 1

      aggregations {
        alignment_period     = each.value.error_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["metric.label.job_type"]
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

resource "google_monitoring_alert_policy" "job_degraded_burst" {
  for_each              = var.task_services
  project               = var.project_id
  display_name          = "[${var.app_name}] Job Execution Degraded Burst: ${local.task_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.degraded_severity

  conditions {
    display_name = "saas.job.result reported degraded status burst"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.job_executions[each.key].name}\" AND metric.label.status = \"degraded\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.degraded_threshold - 1

      aggregations {
        alignment_period     = each.value.degraded_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["metric.label.job_type"]
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}

resource "google_monitoring_alert_policy" "job_latency_p95" {
  for_each              = { for k, v in var.task_services : k => v if v.enable_p95_latency_alert }
  project               = var.project_id
  display_name          = "[${var.app_name}] Job Execution p95 Latency > ${each.value.latency_p95_ms_threshold}ms: ${local.task_display_names[each.key]}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.latency_severity

  conditions {
    display_name = "saas.job.result p95 execution duration exceeded threshold (status=ok)"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND metric.type = \"logging.googleapis.com/user/${google_logging_metric.job_duration_ms[each.key].name}\" AND metric.label.status = \"ok\""
      duration        = each.value.latency_duration
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.latency_p95_ms_threshold

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_PERCENTILE_95"
        cross_series_reducer = "REDUCE_MAX"
        group_by_fields      = ["metric.label.job_type"]
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "1800s"
  }
}
