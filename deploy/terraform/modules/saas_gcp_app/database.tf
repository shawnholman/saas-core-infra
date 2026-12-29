# ==============================================================================
# Per-Environment Logical Cloud SQL Databases, Dual Users (app + migrator),
# and Auto-Wired Secret Manager Connection Strings
# ==============================================================================
resource "google_sql_database" "env_db" {
  for_each = {
    for env_key, cfg in local.cloud_sql_envs : env_key => cfg
    if cfg.create_database
  }

  project  = local.project_id
  name     = each.value.db_name
  instance = var.foundation.cloud_sql_instance_name
}

# Runtime application DB user (locked to NOSUPERUSER NOBYPASSRLS by migrate --lockdown-role)
resource "random_password" "app_db_password" {
  for_each = local.cloud_sql_envs
  length   = 32
  special  = false
}

resource "google_sql_user" "app_db_user" {
  for_each = local.cloud_sql_envs
  project  = local.project_id
  name     = "${each.value.db_user_prefix}_app"
  instance = var.foundation.cloud_sql_instance_name
  password = random_password.app_db_password[each.key].result
}

# Dedicated schema-migration DB user (used exclusively by migrate Cloud Run Jobs)
resource "random_password" "migrator_db_password" {
  for_each = local.cloud_sql_envs
  length   = 32
  special  = false
}

resource "google_sql_user" "migrator_db_user" {
  for_each = local.cloud_sql_envs
  project  = local.project_id
  name     = "${each.value.db_user_prefix}_migrator"
  instance = var.foundation.cloud_sql_instance_name
  password = random_password.migrator_db_password[each.key].result
}

# Auto-managed Secret Manager containers & versions for app and migrator DATABASE_URLs
resource "google_secret_manager_secret" "app_db_url" {
  for_each  = local.cloud_sql_envs
  project   = local.project_id
  secret_id = each.value.app_db_url_secret_id

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "app_db_url" {
  for_each    = local.cloud_sql_envs
  secret      = google_secret_manager_secret.app_db_url[each.key].id
  secret_data = "postgresql://${google_sql_user.app_db_user[each.key].name}:${random_password.app_db_password[each.key].result}@${var.foundation.cloud_sql_private_ip}:5432/${each.value.db_name}?sslmode=require"

  depends_on = [google_sql_database.env_db]
}

resource "google_secret_manager_secret" "migrator_db_url" {
  for_each  = local.cloud_sql_envs
  project   = local.project_id
  secret_id = each.value.migrator_db_url_secret_id

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "migrator_db_url" {
  for_each    = local.cloud_sql_envs
  secret      = google_secret_manager_secret.migrator_db_url[each.key].id
  secret_data = "postgresql://${google_sql_user.migrator_db_user[each.key].name}:${random_password.migrator_db_password[each.key].result}@${var.foundation.cloud_sql_private_ip}:5432/${each.value.db_name}?sslmode=require"

  depends_on = [google_sql_database.env_db]
}

# ==============================================================================
# Shared Cross-Environment Logical PostgreSQL Databases & 3-Role Separation
# (migrator, writer, reader)
# ==============================================================================
resource "google_sql_database" "shared_db" {
  for_each        = local.normalized_shared_dbs
  project         = local.project_id
  name            = each.value.db_name
  instance        = var.foundation.cloud_sql_instance_name
  deletion_policy = each.value.deletion_policy
}

resource "random_password" "shared_migrator_db_password" {
  for_each = local.normalized_shared_dbs
  length   = 32
  special  = false
}

resource "google_sql_user" "shared_migrator_db_user" {
  for_each = local.normalized_shared_dbs
  project  = local.project_id
  name     = "${each.value.db_user_prefix}_migrator"
  instance = var.foundation.cloud_sql_instance_name
  password = random_password.shared_migrator_db_password[each.key].result
}

resource "random_password" "shared_writer_db_password" {
  for_each = local.normalized_shared_dbs
  length   = 32
  special  = false
}

resource "google_sql_user" "shared_writer_db_user" {
  for_each = local.normalized_shared_dbs
  project  = local.project_id
  name     = "${each.value.db_user_prefix}_writer"
  instance = var.foundation.cloud_sql_instance_name
  password = random_password.shared_writer_db_password[each.key].result
}

resource "random_password" "shared_reader_db_password" {
  for_each = local.normalized_shared_dbs
  length   = 32
  special  = false
}

resource "google_sql_user" "shared_reader_db_user" {
  for_each = local.normalized_shared_dbs
  project  = local.project_id
  name     = "${each.value.db_user_prefix}_reader"
  instance = var.foundation.cloud_sql_instance_name
  password = random_password.shared_reader_db_password[each.key].result
}

resource "google_secret_manager_secret" "shared_migrator_db_url" {
  for_each  = local.normalized_shared_dbs
  project   = local.project_id
  secret_id = each.value.migrator_db_url_secret_id

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "shared_migrator_db_url" {
  for_each    = local.normalized_shared_dbs
  secret      = google_secret_manager_secret.shared_migrator_db_url[each.key].id
  secret_data = "postgresql://${google_sql_user.shared_migrator_db_user[each.key].name}:${random_password.shared_migrator_db_password[each.key].result}@${var.foundation.cloud_sql_private_ip}:5432/${each.value.db_name}?sslmode=require"

  depends_on = [google_sql_database.shared_db]
}

resource "google_secret_manager_secret" "shared_writer_db_url" {
  for_each  = local.normalized_shared_dbs
  project   = local.project_id
  secret_id = each.value.writer_db_url_secret_id

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "shared_writer_db_url" {
  for_each    = local.normalized_shared_dbs
  secret      = google_secret_manager_secret.shared_writer_db_url[each.key].id
  secret_data = "postgresql://${google_sql_user.shared_writer_db_user[each.key].name}:${random_password.shared_writer_db_password[each.key].result}@${var.foundation.cloud_sql_private_ip}:5432/${each.value.db_name}?sslmode=require"

  depends_on = [google_sql_database.shared_db]
}

resource "google_secret_manager_secret" "shared_reader_db_url" {
  for_each  = local.normalized_shared_dbs
  project   = local.project_id
  secret_id = each.value.reader_db_url_secret_id

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "shared_reader_db_url" {
  for_each    = local.normalized_shared_dbs
  secret      = google_secret_manager_secret.shared_reader_db_url[each.key].id
  secret_data = "postgresql://${google_sql_user.shared_reader_db_user[each.key].name}:${random_password.shared_reader_db_password[each.key].result}@${var.foundation.cloud_sql_private_ip}:5432/${each.value.db_name}?sslmode=require"

  depends_on = [google_sql_database.shared_db]
}
