locals {
  active_channels          = [for ch in var.notification_channel_ids : ch if ch != null && trimspace(ch) != ""]
  enable_sql_alerts        = var.cloud_sql_instance_name != null && trimspace(var.cloud_sql_instance_name) != ""
  sql_database_id          = local.enable_sql_alerts ? "${var.project_id}:${trimspace(var.cloud_sql_instance_name)}" : ""
  sql_connection_threshold = max(1, floor(var.db_max_connections * 0.8))
}

# ==============================================================================
# 1. HTTPS Uptime Checks & Availability Alert Policies
# ==============================================================================
resource "google_monitoring_uptime_check_config" "https_uptime" {
  for_each     = var.uptime_checks
  project      = var.project_id
  display_name = trimspace(each.value.display_name) != "" ? each.value.display_name : "${var.app_name} ${each.key} HTTPS Uptime"
  timeout      = each.value.timeout
  period       = each.value.period

  http_check {
    path           = each.value.path
    port           = 443
    use_ssl        = true
    validate_ssl   = true
    request_method = "GET"
    headers        = each.value.headers

    accepted_response_status_codes {
      status_class = "STATUS_CLASS_2XX"
    }
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = each.value.host
    }
  }

  dynamic "content_matchers" {
    for_each = trimspace(each.value.expected_substring) != "" ? [each.value.expected_substring] : []
    content {
      content = content_matchers.value
      matcher = "CONTAINS_STRING"
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_monitoring_alert_policy" "uptime_failure" {
  for_each              = var.uptime_checks
  project               = var.project_id
  display_name          = "[${var.app_name}] Uptime Check Failing: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.key}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "CRITICAL"

  conditions {
    display_name = "HTTPS uptime check failing from >= 2 probe locations"

    condition_threshold {
      filter          = "resource.type = \"uptime_url\" AND metric.type = \"monitoring.googleapis.com/uptime_check/check_passed\" AND metric.labels.check_id = \"${google_monitoring_uptime_check_config.https_uptime[each.key].uptime_check_id}\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 1

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.host"]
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
# 2. Cloud Run 5xx Error Ratio (> 2% over 5m) & p95 Latency Regression Alerts
# ==============================================================================
resource "google_monitoring_alert_policy" "cloud_run_5xx_ratio" {
  for_each              = var.cloud_run_services
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud Run 5xx Ratio > ${trimsuffix(replace(format("%.2f", each.value.error_ratio_threshold * 100), "/0+$/", ""), ".")}%: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.service_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "ERROR"

  conditions {
    display_name = "5xx error ratio exceeds threshold over 5 minutes"

    condition_threshold {
      filter             = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${each.value.service_name}\" AND resource.labels.location = \"${var.region}\" AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      denominator_filter = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${each.value.service_name}\" AND resource.labels.location = \"${var.region}\" AND metric.type = \"run.googleapis.com/request_count\""
      duration           = "300s"
      comparison         = "COMPARISON_GT"
      threshold_value    = each.value.error_ratio_threshold

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
      }

      denominator_aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_RATE"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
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

resource "google_monitoring_alert_policy" "cloud_run_p95_latency" {
  for_each              = { for k, v in var.cloud_run_services : k => v if v.enable_p95_latency_alert && v.latency_p95_ms_threshold > 0 }
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud Run p95 Latency > ${each.value.latency_p95_ms_threshold}ms: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.service_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "WARNING"

  conditions {
    display_name = "Request latency p95 exceeds threshold over 5 minutes"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${each.value.service_name}\" AND resource.labels.location = \"${var.region}\" AND metric.type = \"run.googleapis.com/request_latencies\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.latency_p95_ms_threshold

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_PERCENTILE_95"
        cross_series_reducer = "REDUCE_MAX"
        group_by_fields      = ["resource.label.service_name"]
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

resource "google_monitoring_alert_policy" "cloud_run_429_burst" {
  for_each              = { for k, v in var.cloud_run_services : k => v if v.enable_429_alert }
  project               = var.project_id
  display_name          = "[${var.app_name}] HTTP 429 Rate-Limit / Bot Burst >= ${each.value.rate_limit_429_threshold}/${each.value.rate_limit_429_duration}: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.service_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.rate_limit_429_severity

  conditions {
    display_name = "HTTP 429 rate-limit responses exceeded burst threshold"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${each.value.service_name}\" AND resource.labels.location = \"${var.region}\" AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code = \"429\""
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.rate_limit_429_threshold - 1

      aggregations {
        alignment_period     = each.value.rate_limit_429_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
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

resource "google_monitoring_alert_policy" "cloud_run_auth_error_burst" {
  for_each              = { for k, v in var.cloud_run_services : k => v if v.enable_auth_error_alert }
  project               = var.project_id
  display_name          = "[${var.app_name}] HTTP 401/403 Auth Failure Burst >= ${each.value.auth_error_threshold}/${each.value.auth_error_duration}: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.service_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = each.value.auth_error_severity

  conditions {
    display_name = "HTTP 401/403 auth or authorization failures exceeded burst threshold"

    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"${each.value.service_name}\" AND resource.labels.location = \"${var.region}\" AND metric.type = \"run.googleapis.com/request_count\" AND (metric.labels.response_code = \"401\" OR metric.labels.response_code = \"403\")"
      duration        = "0s"
      comparison      = "COMPARISON_GT"
      threshold_value = each.value.auth_error_threshold - 1

      aggregations {
        alignment_period     = each.value.auth_error_duration
        per_series_aligner   = "ALIGN_SUM"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.service_name"]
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
# 3. Cloud Scheduler Execution Failure Alerts (Log-Based)
# ==============================================================================
resource "google_monitoring_alert_policy" "scheduler_failures" {
  for_each              = var.cloud_scheduler_jobs
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud Scheduler Failure: ${trimspace(each.value.display_name) != "" ? each.value.display_name : each.value.job_name}"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "ERROR"

  conditions {
    display_name = "Cloud Scheduler job logged an ERROR execution attempt"

    condition_matched_log {
      filter = "resource.type=\"cloud_scheduler_job\" AND resource.labels.job_id=\"${each.value.job_name}\" AND resource.labels.location=\"${var.region}\" AND severity>=ERROR"
    }
  }

  alert_strategy {
    notification_rate_limit {
      period = "300s"
    }
    auto_close = "3600s"
  }
}

# ==============================================================================
# 4. Shared Cloud SQL Health Alerts (CPU > 80%, Disk > 80%, Connections > 80%)
# ==============================================================================
resource "google_monitoring_alert_policy" "cloud_sql_cpu" {
  count                 = local.enable_sql_alerts ? 1 : 0
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud SQL CPU > 80% (${var.cloud_sql_instance_name})"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "WARNING"

  conditions {
    display_name = "Cloud SQL CPU utilization above 80% for 5 minutes"

    condition_threshold {
      filter          = "resource.type = \"cloudsql_database\" AND resource.labels.database_id = \"${local.sql_database_id}\" AND metric.type = \"cloudsql.googleapis.com/database/cpu/utilization\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0.8

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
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

resource "google_monitoring_alert_policy" "cloud_sql_disk" {
  count                 = local.enable_sql_alerts ? 1 : 0
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud SQL Disk > 80% (${var.cloud_sql_instance_name})"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "CRITICAL"

  conditions {
    display_name = "Cloud SQL disk utilization above 80% for 5 minutes"

    condition_threshold {
      filter          = "resource.type = \"cloudsql_database\" AND resource.labels.database_id = \"${local.sql_database_id}\" AND metric.type = \"cloudsql.googleapis.com/database/disk/utilization\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 0.8

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }

      trigger {
        count = 1
      }
    }
  }

  alert_strategy {
    auto_close = "3600s"
  }
}

resource "google_monitoring_alert_policy" "cloud_sql_connections" {
  count                 = local.enable_sql_alerts ? 1 : 0
  project               = var.project_id
  display_name          = "[${var.app_name}] Cloud SQL Connections > 80% (${local.sql_connection_threshold}/${var.db_max_connections})"
  combiner              = "OR"
  notification_channels = local.active_channels
  severity              = "CRITICAL"

  conditions {
    display_name = "PostgreSQL active backends above 80% of max_connections for 5 minutes"

    condition_threshold {
      filter          = "resource.type = \"cloudsql_database\" AND resource.labels.database_id = \"${local.sql_database_id}\" AND metric.type = \"cloudsql.googleapis.com/database/postgresql/num_backends\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = local.sql_connection_threshold

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_MAX"
        cross_series_reducer = "REDUCE_SUM"
        group_by_fields      = ["resource.label.database_id"]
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
