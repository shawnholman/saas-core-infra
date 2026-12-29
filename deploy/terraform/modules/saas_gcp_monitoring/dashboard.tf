locals {
  effective_dashboard_name = trimspace(var.dashboard_display_name) != "" ? trimspace(var.dashboard_display_name) : "${var.app_name} — System Health & X-Ray"
  effective_dashboard_sql_instance = (
    (var.dashboard_cloud_sql_instance_name == null ? "" : trimspace(var.dashboard_cloud_sql_instance_name)) != ""
    ? trimspace(var.dashboard_cloud_sql_instance_name)
    : (local.enable_sql_alerts ? trimspace(var.cloud_sql_instance_name) : "")
  )
  effective_dashboard_sql_db_id = local.effective_dashboard_sql_instance != "" ? "${var.project_id}:${local.effective_dashboard_sql_instance}" : ""
  escaped_sql_db_id             = local.effective_dashboard_sql_db_id != "" ? replace(replace(local.effective_dashboard_sql_db_id, "\\", "\\\\"), "\"", "\\\"") : ""

  effective_dashboard_services = distinct(concat(
    [for svc in values(var.cloud_run_services) : svc.service_name],
    var.dashboard_cloud_run_services,
  ))
  escaped_dashboard_services = [
    for svc in local.effective_dashboard_services : replace(replace(svc, "\\", "\\\\"), "\"", "\\\"")
  ]

  sorted_fleet_keys = sort(keys(var.worker_fleets))
  sorted_task_keys  = sort(keys(var.task_services))
  sorted_cron_keys  = sort(keys(var.cron_services))
  sorted_hc_keys    = sort(keys(var.health_check_alerts))
  sorted_queue_keys = sort(keys(var.cloud_tasks_queues))

  has_worker_section              = length(local.sorted_fleet_keys) > 0
  has_task_section                = length(local.sorted_task_keys) > 0
  enable_default_task_xray_active = local.has_task_section && var.enable_default_task_xray

  task_xray_service_clause = join(" OR ", [
    for svc in sort(distinct(values(local.escaped_task_services))) : "resource.labels.service_name=\"${svc}\""
  ])
  task_hc_xray_service_clause = join(" OR ", [
    for svc in sort(distinct(concat(
      values(local.escaped_task_services),
      values(local.escaped_hc_services),
    ))) : "resource.labels.service_name=\"${svc}\""
  ])

  caller_xray_filter_defaults = {
    for f in var.xray_filters : f.variable => f.default_value...
  }
  # Restrict default filter bar variables to always-present fields on saas.job.result;
  # optional exclude_none fields (resource_id, tenant_id, trace_id, reason_code) would
  # drop normal rows in Cloud Logging when absent.
  default_task_xray_filter_names = local.enable_default_task_xray_active ? [
    "job_type",
    "status",
  ] : []
  default_task_xray_filters = [
    for name in local.default_task_xray_filter_names : {
      variable      = name
      default_value = try(local.caller_xray_filter_defaults[name][0], "")
    }
  ]
  custom_non_overlapping_xray_filters = [
    for f in var.xray_filters : {
      variable      = f.variable
      default_value = f.default_value
    }
    if !contains(local.default_task_xray_filter_names, f.variable)
  ]
  effective_xray_filters = concat(
    local.default_task_xray_filters,
    local.custom_non_overlapping_xray_filters,
  )

  default_task_xray_guide_markdown = chomp(<<-EOT
    Use the dashboard filter bar (`job_type`, `status`) to filter discrete job executions (`saas.job.result`); leave filters empty to view all recent jobs and degraded/failed health checks (`saas.health_check`).
    For optional fields omitted on normal rows, click **View in Logs Explorer** and append: `jsonPayload.resource_id="..."`, `jsonPayload.tenant_id="..."`, `jsonPayload.trace_id="..."`, or `jsonPayload.reason_code="..."`.
  EOT
  )
  effective_xray_guide_markdown = (
    trimspace(var.xray_guide_markdown) != ""
    ? var.xray_guide_markdown
    : (local.enable_default_task_xray_active ? local.default_task_xray_guide_markdown : "")
  )

  default_task_xray_log_streams = local.enable_default_task_xray_active ? [
    {
      title  = "Discrete Job Executions (saas.job.result)"
      filter = "resource.type=\"cloud_run_revision\" AND (${local.task_xray_service_clause}) AND jsonPayload.event=\"saas.job.result\" AND jsonPayload.job_type=~\"$${job_type}\" AND jsonPayload.status=~\"$${status}\""
      width  = 48
      height = 18
    },
    {
      title  = "Failed / Degraded Health Checks (saas.health_check)"
      filter = "resource.type=\"cloud_run_revision\" AND (${local.task_hc_xray_service_clause}) AND jsonPayload.event=\"saas.health_check\" AND (jsonPayload.outcome=\"degraded\" OR jsonPayload.outcome=\"failed\")"
      width  = 48
      height = 12
    },
  ] : []

  effective_xray_log_streams = concat(
    local.default_task_xray_log_streams,
    var.xray_log_streams,
  )

  has_xray_guide    = trimspace(local.effective_xray_guide_markdown) != "" && length(local.effective_xray_log_streams) > 0
  has_xray_section  = length(local.effective_xray_log_streams) > 0
  has_http_section  = length(local.effective_dashboard_services) > 0
  has_cron_section  = length(local.sorted_cron_keys) > 0
  has_hc_section    = length(local.sorted_hc_keys) > 0
  has_queue_section = length(local.sorted_queue_keys) > 0
  has_sql_section   = local.effective_dashboard_sql_db_id != ""

  # Dynamic mosaic row heights (48-column grid) so sections pack cleanly with zero overlaps.
  worker_row_height = 36 # 4 scorecard + 14 capacity/instances + 14 cpu/mem + 4 spacer/margin
  task_row_heights = [
    for tk in local.sorted_task_keys : (var.task_services[tk].track_llm_invocations ? 36 : 20)
  ]
  task_row_offsets = [
    for idx in range(length(local.sorted_task_keys)) : sum(
      concat([0], slice(local.task_row_heights, 0, idx))
    )
  ]
  task_section_height = length(local.task_row_heights) > 0 ? sum(local.task_row_heights) : 0

  xray_stream_offsets = [
    for idx in range(length(local.effective_xray_log_streams)) : sum(
      concat([0], [for prev in slice(local.effective_xray_log_streams, 0, idx) : prev.height])
    )
  ]
  xray_streams_height = length(local.effective_xray_log_streams) > 0 ? sum([for s in local.effective_xray_log_streams : s.height]) : 0

  y_worker = 0
  y_task   = local.y_worker + (local.has_worker_section ? length(local.sorted_fleet_keys) * local.worker_row_height : 0)
  y_xray   = local.y_task + local.task_section_height
  y_guide  = local.y_xray
  y_logs   = local.y_guide + (local.has_xray_guide ? 6 : 0)
  y_http   = local.y_logs + local.xray_streams_height
  y_ops    = local.y_http + (local.has_http_section ? 32 : 0)
  y_queues = local.y_ops + ((local.has_cron_section || local.has_hc_section) ? 16 : 0)
  y_sql    = local.y_queues + (local.has_queue_section ? 16 : 0)
  y_extra  = local.y_sql + (local.has_sql_section ? 16 : 0)

  worker_tiles = flatten([
    for f_idx, fk in local.sorted_fleet_keys : [
      {
        xPos   = 0
        yPos   = local.y_worker + f_idx * local.worker_row_height
        width  = 10
        height = 4
        widget = {
          title = "${local.worker_display_names[fk]}: Active Units"
          scorecard = {
            timeSeriesQuery = {
              timeSeriesFilter = {
                filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_active_units[fk].name}\""
                aggregation = {
                  # REDUCE_SUM: each worker shard reports its own hosted active_units count.
                  # Note: brief rolling-deploy overlaps can transiently double-count transitioning shards.
                  alignmentPeriod    = "120s"
                  perSeriesAligner   = "ALIGN_PERCENTILE_95"
                  crossSeriesReducer = "REDUCE_SUM"
                }
              }
            }
            thresholds = [
              {
                color     = "RED"
                direction = "BELOW"
                value     = 1
                label     = "Zero Active"
              }
            ]
          }
        }
      },
      {
        xPos   = 10
        yPos   = local.y_worker + f_idx * local.worker_row_height
        width  = 10
        height = 4
        widget = {
          title = "${local.worker_display_names[fk]}: Expected Units"
          scorecard = {
            timeSeriesQuery = {
              timeSeriesFilter = {
                filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_expected_units[fk].name}\""
                aggregation = {
                  # REDUCE_MAX: every worker reports the fleet-wide expected_units total.
                  alignmentPeriod    = "120s"
                  perSeriesAligner   = "ALIGN_PERCENTILE_95"
                  crossSeriesReducer = "REDUCE_MAX"
                }
              }
            }
          }
        }
      },
      {
        xPos   = 20
        yPos   = local.y_worker + f_idx * local.worker_row_height
        width  = 10
        height = 4
        widget = {
          title = "${local.worker_display_names[fk]}: Unassigned Gap Alerts (5m)"
          scorecard = {
            timeSeriesQuery = {
              timeSeriesFilter = {
                filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_unassigned_gap[fk].name}\""
                aggregation = {
                  alignmentPeriod    = "300s"
                  perSeriesAligner   = "ALIGN_SUM"
                  crossSeriesReducer = "REDUCE_SUM"
                }
              }
            }
            thresholds = [
              {
                color     = "RED"
                direction = "ABOVE"
                value     = 0
                label     = "Gap Detected"
              }
            ]
          }
        }
      },
      {
        xPos   = 30
        yPos   = local.y_worker + f_idx * local.worker_row_height
        width  = 9
        height = 4
        widget = {
          title = "${local.worker_display_names[fk]}: Active Containers"
          scorecard = {
            timeSeriesQuery = {
              timeSeriesFilter = {
                filter = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[fk]}\" AND metric.type=\"run.googleapis.com/container/instance_count\" AND metric.labels.state=\"active\""
                aggregation = {
                  alignmentPeriod    = "60s"
                  perSeriesAligner   = "ALIGN_MAX"
                  crossSeriesReducer = "REDUCE_SUM"
                }
              }
            }
          }
        }
      },
      {
        xPos   = 39
        yPos   = local.y_worker + f_idx * local.worker_row_height
        width  = 9
        height = 4
        widget = {
          title = "${local.worker_display_names[fk]}: Errors (5m)"
          scorecard = {
            timeSeriesQuery = {
              timeSeriesFilter = {
                filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_errors[fk].name}\""
                aggregation = {
                  alignmentPeriod    = "300s"
                  perSeriesAligner   = "ALIGN_SUM"
                  crossSeriesReducer = "REDUCE_SUM"
                }
              }
            }
            thresholds = [
              {
                color     = "YELLOW"
                direction = "ABOVE"
                value     = 0
                label     = "Errors"
              }
            ]
          }
        }
      },
      {
        xPos   = 0
        yPos   = local.y_worker + f_idx * local.worker_row_height + 4
        width  = 24
        height = 14
        widget = {
          title = "${local.worker_display_names[fk]}: Active vs. Expected Units Over Time"
          xyChart = {
            dataSets = [
              {
                legendTemplate = "Active Units"
                plotType       = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_active_units[fk].name}\""
                    aggregation = {
                      # REDUCE_SUM: each worker shard reports its own hosted active_units count.
                      # Note: brief rolling-deploy overlaps can transiently double-count transitioning shards.
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_SUM"
                    }
                  }
                }
              },
              {
                legendTemplate = "Expected Units"
                plotType       = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_expected_units[fk].name}\""
                    aggregation = {
                      # REDUCE_MAX: every worker reports the fleet-wide expected_units total.
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 24
        yPos   = local.y_worker + f_idx * local.worker_row_height + 4
        width  = 24
        height = 14
        widget = {
          title = "${local.worker_display_names[fk]}: Zero-Active & Unassigned Gap Signals"
          xyChart = {
            dataSets = [
              {
                legendTemplate = "Zero-Active Heartbeats"
                plotType       = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_zero_active[fk].name}\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_SUM"
                      crossSeriesReducer = "REDUCE_SUM"
                    }
                  }
                }
              },
              {
                legendTemplate = "Unassigned Gap Heartbeats"
                plotType       = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.worker_unassigned_gap[fk].name}\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_SUM"
                      crossSeriesReducer = "REDUCE_SUM"
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 0
        yPos   = local.y_worker + f_idx * local.worker_row_height + 18
        width  = 24
        height = 14
        widget = {
          title = "${local.worker_display_names[fk]}: Worker CPU Utilization (p95)"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[fk]}\" AND metric.type=\"run.googleapis.com/container/cpu/utilizations\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                      groupByFields      = ["resource.label.service_name"]
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 24
        yPos   = local.y_worker + f_idx * local.worker_row_height + 18
        width  = 24
        height = 14
        widget = {
          title = "${local.worker_display_names[fk]}: Worker Memory Utilization (p95)"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.escaped_worker_services[fk]}\" AND metric.type=\"run.googleapis.com/container/memory/utilizations\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                      groupByFields      = ["resource.label.service_name"]
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  task_tiles = flatten([
    for t_idx, tk in local.sorted_task_keys : concat(
      [
        {
          xPos   = 0
          yPos   = local.y_task + local.task_row_offsets[t_idx]
          width  = var.task_services[tk].track_llm_invocations ? 10 : 12
          height = 4
          widget = {
            title = "${local.task_display_names[tk]}: Executions (5m)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\""
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
            }
          }
        },
        {
          xPos   = var.task_services[tk].track_llm_invocations ? 10 : 12
          yPos   = local.y_task + local.task_row_offsets[t_idx]
          width  = var.task_services[tk].track_llm_invocations ? 10 : 12
          height = 4
          widget = {
            title = "${local.task_display_names[tk]}: Errors (5m)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\" AND metric.label.status=\"error\""
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              thresholds = [
                {
                  color     = "RED"
                  direction = "ABOVE"
                  value     = 0
                  label     = "Errors"
                }
              ]
            }
          }
        },
        {
          xPos   = var.task_services[tk].track_llm_invocations ? 20 : 24
          yPos   = local.y_task + local.task_row_offsets[t_idx]
          width  = var.task_services[tk].track_llm_invocations ? 10 : 12
          height = 4
          widget = {
            title = "${local.task_display_names[tk]}: Degraded (5m)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\" AND metric.label.status=\"degraded\""
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
              thresholds = [
                {
                  color     = "YELLOW"
                  direction = "ABOVE"
                  value     = 0
                  label     = "Degraded"
                }
              ]
            }
          }
        },
        {
          xPos   = var.task_services[tk].track_llm_invocations ? 30 : 36
          yPos   = local.y_task + local.task_row_offsets[t_idx]
          width  = var.task_services[tk].track_llm_invocations ? 9 : 12
          height = 4
          widget = {
            title = "${local.task_display_names[tk]}: Skipped (5m)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\" AND metric.label.status=\"skipped\""
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
            }
          }
        },
      ],
      [
        for _ in(var.task_services[tk].track_llm_invocations ? [1] : []) : {
          xPos   = 39
          yPos   = local.y_task + local.task_row_offsets[t_idx]
          width  = 9
          height = 4
          widget = {
            title = "${local.task_display_names[tk]}: LLM-Invoked (5m)"
            scorecard = {
              timeSeriesQuery = {
                timeSeriesFilter = {
                  filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_llm_invoked[tk].name}\""
                  aggregation = {
                    alignmentPeriod    = "300s"
                    perSeriesAligner   = "ALIGN_SUM"
                    crossSeriesReducer = "REDUCE_SUM"
                  }
                }
              }
            }
          }
        }
      ],
      [
        {
          xPos   = 0
          yPos   = local.y_task + local.task_row_offsets[t_idx] + 4
          width  = 24
          height = 14
          widget = {
            title = "${local.task_display_names[tk]}: Executions by Job Type & Status"
            xyChart = {
              dataSets = [
                {
                  plotType = "STACKED_BAR"
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_SUM"
                        crossSeriesReducer = "REDUCE_SUM"
                        groupByFields      = ["metric.label.job_type", "metric.label.status"]
                      }
                    }
                  }
                }
              ]
            }
          }
        },
        {
          xPos   = 24
          yPos   = local.y_task + local.task_row_offsets[t_idx] + 4
          width  = 24
          height = 14
          widget = {
            title = "${local.task_display_names[tk]}: Execution Duration (p95 ms) by Job Type & Status"
            xyChart = {
              dataSets = [
                {
                  plotType = "LINE"
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_duration_ms[tk].name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_PERCENTILE_95"
                        crossSeriesReducer = "REDUCE_MAX"
                        groupByFields      = ["metric.label.job_type", "metric.label.status"]
                      }
                    }
                  }
                }
              ]
            }
          }
        },
      ],
      [
        for _ in(var.task_services[tk].track_llm_invocations ? [1] : []) : {
          xPos   = 0
          yPos   = local.y_task + local.task_row_offsets[t_idx] + 18
          width  = 48
          height = 14
          widget = {
            title = "${local.task_display_names[tk]}: Total Executions vs. LLM-Invoked"
            xyChart = {
              dataSets = [
                {
                  legendTemplate = "Total Executions"
                  plotType       = "LINE"
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_executions[tk].name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_SUM"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                },
                {
                  legendTemplate = "LLM-Invoked"
                  plotType       = "LINE"
                  timeSeriesQuery = {
                    timeSeriesFilter = {
                      filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.job_llm_invoked[tk].name}\""
                      aggregation = {
                        alignmentPeriod    = "60s"
                        perSeriesAligner   = "ALIGN_SUM"
                        crossSeriesReducer = "REDUCE_SUM"
                      }
                    }
                  }
                }
              ]
            }
          }
        }
      ],
    )
  ])

  guide_tiles = flatten([
    for _ in(local.has_xray_guide ? [1] : []) : [
      {
        xPos   = 0
        yPos   = local.y_guide
        width  = 48
        height = 6
        widget = {
          title = "Interactive X-Ray Drill-Down Guide"
          text = {
            content = local.effective_xray_guide_markdown
            format  = "MARKDOWN"
          }
        }
      }
    ]
  ])

  xray_log_tiles = [
    for idx, stream in local.effective_xray_log_streams : {
      xPos   = 0
      yPos   = local.y_logs + local.xray_stream_offsets[idx]
      width  = stream.width
      height = stream.height
      widget = {
        title = stream.title
        logsPanel = {
          filter        = stream.filter
          resourceNames = ["projects/${var.project_id}"]
        }
      }
    }
  ]

  http_tiles = flatten([
    for _ in(local.has_http_section ? [1] : []) : [
      {
        xPos   = 0
        yPos   = local.y_http
        width  = 24
        height = 16
        widget = {
          title = "Cloud Run Request Rate by Service & Status"
          xyChart = {
            dataSets = [
              {
                plotType = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/request_count\" AND (${join(" OR ", [for svc in local.escaped_dashboard_services : "resource.labels.service_name=\"${svc}\""])})"
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_RATE"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["resource.label.service_name", "metric.label.response_code_class"]
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 24
        yPos   = local.y_http
        width  = 24
        height = 16
        widget = {
          title = "Cloud Run Request Latency (p95 ms)"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/request_latencies\" AND (${join(" OR ", [for svc in local.escaped_dashboard_services : "resource.labels.service_name=\"${svc}\""])})"
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                      groupByFields      = ["resource.label.service_name"]
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 0
        yPos   = local.y_http + 16
        width  = 24
        height = 16
        widget = {
          title = "Cloud Run Auth, Probe & Rate-Limit Responses (401/403/404/429)"
          xyChart = {
            dataSets = [
              {
                plotType = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/request_count\" AND (metric.labels.response_code=\"401\" OR metric.labels.response_code=\"403\" OR metric.labels.response_code=\"404\" OR metric.labels.response_code=\"429\") AND (${join(" OR ", [for svc in local.escaped_dashboard_services : "resource.labels.service_name=\"${svc}\""])})"
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_SUM"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["resource.label.service_name", "metric.label.response_code"]
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 24
        yPos   = local.y_http + 16
        width  = 24
        height = 16
        widget = {
          title = "Cloud Run Active Container Instances"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"run.googleapis.com/container/instance_count\" AND metric.labels.state=\"active\" AND (${join(" OR ", [for svc in local.escaped_dashboard_services : "resource.labels.service_name=\"${svc}\""])})"
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_MAX"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["resource.label.service_name"]
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  cron_tiles = flatten([
    for _ in(local.has_cron_section ? [1] : []) : [
      {
        xPos   = 0
        yPos   = local.y_ops
        width  = local.has_hc_section ? 24 : 48
        height = 16
        widget = {
          title = "Cron Items Processed by Task (saas.cron.result)"
          xyChart = {
            dataSets = [
              for ck in local.sorted_cron_keys : {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.cron_items_processed[ck].name}\""
                    aggregation = {
                      alignmentPeriod    = "300s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                      groupByFields      = ["metric.label.cron_task", "metric.label.status"]
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  hc_tiles = flatten([
    for _ in(local.has_hc_section ? [1] : []) : [
      {
        xPos   = local.has_cron_section ? 24 : 0
        yPos   = local.y_ops
        width  = local.has_cron_section ? 24 : 48
        height = 16
        widget = {
          title = "Exception-First Health Check Failures (saas.health_check)"
          xyChart = {
            dataSets = [
              for hk in local.sorted_hc_keys : {
                plotType = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_run_revision\" AND metric.type=\"logging.googleapis.com/user/${google_logging_metric.health_check_failures[hk].name}\""
                    aggregation = {
                      alignmentPeriod    = "300s"
                      perSeriesAligner   = "ALIGN_SUM"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["metric.label.check_key"]
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  queue_tiles = flatten([
    for _ in(local.has_queue_section ? [1] : []) : [
      {
        xPos   = 0
        yPos   = local.y_queues
        width  = 48
        height = 16
        widget = {
          title = "Cloud Tasks Queue Depth"
          xyChart = {
            dataSets = [
              for qk in local.sorted_queue_keys : {
                legendTemplate = var.cloud_tasks_queues[qk].queue_name
                plotType       = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloud_tasks_queue\" AND resource.labels.queue_id=\"${local.escaped_queue_names[qk]}\" AND resource.labels.location=\"${local.escaped_region}\" AND metric.type=\"cloudtasks.googleapis.com/queue/depth\""
                    aggregation = {
                      alignmentPeriod  = "60s"
                      perSeriesAligner = "ALIGN_MAX"
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  sql_tiles = flatten([
    for _ in(local.has_sql_section ? [1] : []) : [
      {
        xPos   = 0
        yPos   = local.y_sql
        width  = 24
        height = 16
        widget = {
          title = "Cloud SQL Active Connections (${local.effective_dashboard_sql_instance})"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloudsql_database\" AND resource.labels.database_id=\"${local.escaped_sql_db_id}\" AND metric.type=\"cloudsql.googleapis.com/database/postgresql/num_backends\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_MAX"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["resource.label.database_id"]
                    }
                  }
                }
              }
            ]
          }
        }
      },
      {
        xPos   = 24
        yPos   = local.y_sql
        width  = 24
        height = 16
        widget = {
          title = "Cloud SQL CPU Utilization (${local.effective_dashboard_sql_instance})"
          xyChart = {
            dataSets = [
              {
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"cloudsql_database\" AND resource.labels.database_id=\"${local.escaped_sql_db_id}\" AND metric.type=\"cloudsql.googleapis.com/database/cpu/utilization\""
                    aggregation = {
                      alignmentPeriod  = "60s"
                      perSeriesAligner = "ALIGN_MEAN"
                    }
                  }
                }
              }
            ]
          }
        }
      }
    ]
  ])

  extra_tiles_shifted = [
    for t in var.extra_dashboard_tiles : merge(t, { yPos = local.y_extra + t.yPos })
  ]

  all_dashboard_tiles = concat(
    local.worker_tiles,
    local.task_tiles,
    local.guide_tiles,
    local.xray_log_tiles,
    local.http_tiles,
    local.cron_tiles,
    local.hc_tiles,
    local.queue_tiles,
    local.sql_tiles,
    local.extra_tiles_shifted,
  )

  dashboard_filter_defs = [
    for f in local.effective_xray_filters : {
      filterType       = "VALUE_ONLY"
      templateVariable = f.variable
      valueType        = "STRING"
      stringValue      = f.default_value
    }
  ]
}

resource "google_monitoring_dashboard" "health_xray" {
  count   = var.enable_health_dashboard ? 1 : 0
  project = var.project_id

  dashboard_json = jsonencode(merge(
    {
      displayName = local.effective_dashboard_name
      mosaicLayout = {
        columns = 48
        tiles   = local.all_dashboard_tiles
      }
    },
    length(local.dashboard_filter_defs) > 0 ? { dashboardFilters = local.dashboard_filter_defs } : {},
  ))
}
