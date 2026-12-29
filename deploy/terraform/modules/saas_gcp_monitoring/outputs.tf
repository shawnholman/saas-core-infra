output "uptime_check_ids" {
  description = "Map of uptime check keys to Cloud Monitoring uptime check IDs"
  value       = { for k, v in google_monitoring_uptime_check_config.https_uptime : k => v.uptime_check_id }
}

output "alert_policy_names" {
  description = "Summary of provisioned Cloud Monitoring alert policy resource names"
  value = {
    uptime                = { for k, v in google_monitoring_alert_policy.uptime_failure : k => v.name }
    cloud_run_5xx         = { for k, v in google_monitoring_alert_policy.cloud_run_5xx_ratio : k => v.name }
    cloud_run_p95         = { for k, v in google_monitoring_alert_policy.cloud_run_p95_latency : k => v.name }
    cloud_run_429         = { for k, v in google_monitoring_alert_policy.cloud_run_429_burst : k => v.name }
    cloud_run_auth_errors = { for k, v in google_monitoring_alert_policy.cloud_run_auth_error_burst : k => v.name }
    scheduler             = { for k, v in google_monitoring_alert_policy.scheduler_failures : k => v.name }
    cloud_sql_alerts = compact([
      try(google_monitoring_alert_policy.cloud_sql_cpu[0].name, ""),
      try(google_monitoring_alert_policy.cloud_sql_disk[0].name, ""),
      try(google_monitoring_alert_policy.cloud_sql_connections[0].name, ""),
    ])
    worker_zero_active    = { for k, v in google_monitoring_alert_policy.worker_zero_active : k => v.name }
    worker_unassigned_gap = { for k, v in google_monitoring_alert_policy.worker_unassigned_gap : k => v.name }
    worker_errors         = { for k, v in google_monitoring_alert_policy.worker_errors : k => v.name }
    health_checks         = { for k, v in google_monitoring_alert_policy.health_check_failure_burst : k => v.name }
    cloud_tasks_depth     = { for k, v in google_monitoring_alert_policy.cloud_tasks_depth : k => v.name }
    job_failures          = { for k, v in google_monitoring_alert_policy.job_failure_burst : k => v.name }
    job_degraded          = { for k, v in google_monitoring_alert_policy.job_degraded_burst : k => v.name }
    job_latency_p95       = { for k, v in google_monitoring_alert_policy.job_latency_p95 : k => v.name }
  }
}

output "dashboard_resource_name" {
  description = "Full Cloud Monitoring dashboard resource name (`projects/<id>/dashboards/<dashboard_id>`), or null when disabled"
  value       = try(google_monitoring_dashboard.health_xray[0].id, null)
}

output "dashboard_id" {
  description = "Short Cloud Monitoring dashboard ID for deep-link URL construction, or null when disabled"
  value       = try(element(split("/", google_monitoring_dashboard.health_xray[0].id), length(split("/", google_monitoring_dashboard.health_xray[0].id)) - 1), null)
}

output "dashboard_url" {
  description = "Direct Google Cloud Console URL to the Health & X-Ray dashboard, or null when disabled"
  value = try(
    "https://console.cloud.google.com/monitoring/dashboards/builder/${element(split("/", google_monitoring_dashboard.health_xray[0].id), length(split("/", google_monitoring_dashboard.health_xray[0].id)) - 1)}?project=${var.project_id}",
    null,
  )
}

output "dashboard_next_y" {
  description = "First free mosaicLayout row (yPos) after built-in dashboard sections, before extra_dashboard_tiles, or null when disabled"
  value       = var.enable_health_dashboard ? local.y_extra : null
}

output "log_metric_names" {
  description = "Map of provisioned low-cardinality log-based metric names by trait category"
  value = {
    worker_active_units   = { for k, v in google_logging_metric.worker_active_units : k => v.name }
    worker_expected_units = { for k, v in google_logging_metric.worker_expected_units : k => v.name }
    worker_zero_active    = { for k, v in google_logging_metric.worker_zero_active : k => v.name }
    worker_unassigned_gap = { for k, v in google_logging_metric.worker_unassigned_gap : k => v.name }
    worker_errors         = { for k, v in google_logging_metric.worker_errors : k => v.name }
    cron_items_processed  = { for k, v in google_logging_metric.cron_items_processed : k => v.name }
    health_check_failures = { for k, v in google_logging_metric.health_check_failures : k => v.name }
    job_executions        = { for k, v in google_logging_metric.job_executions : k => v.name }
    job_duration_ms       = { for k, v in google_logging_metric.job_duration_ms : k => v.name }
    job_llm_invoked       = { for k, v in google_logging_metric.job_llm_invoked : k => v.name }
  }
}
