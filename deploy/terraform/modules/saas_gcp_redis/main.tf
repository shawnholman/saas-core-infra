# ==============================================================================
# Reusable Product-Agnostic GCP Redis Module (Memorystore or Self-Hosted COS VM)
#
# Modes:
# - "memorystore" (default, enterprise prod): Cloud Memorystore for Redis 7.2
#   over Private Service Access with AUTH enabled.
# - "self_hosted" ($0/mo Always Free e2-micro in us-east1): Private-IP-only
#   Shielded Container-Optimized OS VM running non-root read-only Redis 7.2
#   pulled via Private Google Access, with per-client Redis 7.2 ACLs stored in
#   Secret Manager (RAM-only tmpfs, zero secrets in GCE metadata or on disk).
# ==============================================================================
locals {
  is_memorystore = var.redis_mode == "memorystore"
  is_self_hosted = var.redis_mode == "self_hosted"

  effective_zone        = trimspace(var.zone) != "" ? trimspace(var.zone) : "${var.region}-b"
  effective_ar_location = trimspace(var.docker_registry_repo_location) != "" ? trimspace(var.docker_registry_repo_location) : var.region
  effective_memory_gb   = var.memory_size_gb != null ? var.memory_size_gb : (var.high_availability_mode ? 2 : 1)

  raw_sa_id = lower(replace("${var.name_prefix}-sa", "_", "-"))
  vm_sa_account_id = trimspace(var.service_account_id) != "" ? trimspace(var.service_account_id) : (
    length(local.raw_sa_id) <= 30
    ? local.raw_sa_id
    : "${replace(substr(local.raw_sa_id, 0, 23), "/-+$/", "")}-${substr(md5(local.raw_sa_id), 0, 6)}"
  )

  vm_network_tag = "${var.name_prefix}-vm"
  acl_secret_id  = "${upper(replace(var.name_prefix, "-", "_"))}_ACL_FILE"

  normalized_clients = {
    for k, c in var.acl_clients : k => {
      secret_id              = c.secret_id
      username               = c.username != null && trimspace(c.username) != "" ? trimspace(c.username) : k
      key_prefixes           = c.key_prefixes
      read_only_key_prefixes = c.read_only_key_prefixes
      channel_prefixes       = c.channel_prefixes != null ? c.channel_prefixes : c.key_prefixes
      channel_patterns       = c.channel_patterns
      allow_lua              = c.allow_lua
      allow_info             = c.allow_info
    }
  }

  # Deterministic Redis 7.2 per-client ACL directives (non-secret rules separated from passwords).
  # Key/channel prefixes match ^[A-Za-z0-9:_-]{2,128}$; read_only_key_prefixes emit Redis 7.0+ `%R~`
  # strictly read-only patterns (e.g. control-plane revocation watermarks); `resetchannels` precedes
  # explicit `&...` channel rules (channel_patterns match ^[A-Za-z0-9:_*-]{2,128}$ under channel_prefixes).
  # -@scripting is ALWAYS emitted so SCRIPT FLUSH/KILL/LOAD and FUNCTION * remain denied even when
  # allow_lua = true selectively re-enables eval/evalsha/eval_ro/evalsha_ro; -pubsub denies PUBSUB
  # introspection (CHANNELS/NUMSUB/NUMPAT) while keeping PUBLISH/SUBSCRIBE/PSUBSCRIBE allowed.
  acl_client_rules = {
    for k, c in local.normalized_clients : k => join(" ", compact([
      join(" ", distinct([for p in c.key_prefixes : "~${p}*"])),
      join(" ", distinct([for p in c.read_only_key_prefixes : "%R~${p}*"])),
      "resetchannels",
      join(" ", distinct(concat(
        [for p in c.channel_prefixes : "&${p}*"],
        [for pat in c.channel_patterns : "&${pat}"],
      ))),
      "+@all",
      "-@admin",
      "-@dangerous",
      "-@scripting",
      "-pubsub",
      c.allow_lua ? "+eval +evalsha +eval_ro +evalsha_ro" : "",
      c.allow_info ? "+info" : "",
    ]))
  }

  acl_lines = local.is_self_hosted ? concat(
    [
      "user default off",
      "user _acl_reloader on >${random_password.acl_reloader_password[0].result} -@all +acl|load",
    ],
    [
      for k in sort(keys(local.normalized_clients)) :
      "user ${local.normalized_clients[k].username} on >${random_password.client_password[k].result} ${local.acl_client_rules[k]}"
    ],
  ) : []
  acl_file_content = local.is_self_hosted ? "${join("\n", local.acl_lines)}\n" : ""

  docker_registry_host = local.is_self_hosted && trimspace(var.docker_image) != "" ? split("/", trimspace(var.docker_image))[0] : ""

  # Zero-downtime Secret Manager ACL sync & hot-reload script:
  # - Fetches users.acl from Secret Manager over Private Google Access into RAM-only /run/redis/acl/
  # - Validates `user default off` and `_acl_reloader` before atomically replacing users.acl
  # - Mounts the parent directory (/run/redis/acl:/etc/redis/acl:ro) so atomic mv is visible inside Docker
  # - Runs `redis-cli --user _acl_reloader ACL LOAD` via RAM-only --env-file (zero cmdline secret leak,
  #   zero downtime, zero VM recreation on future app onboarding) and rolls back on reload error.
  cos_acl_sync_script = <<-EOF
    #!/bin/bash
    set -euo pipefail

    PROJECT_ID="${var.project_id}"
    ACL_SECRET_ID="${local.acl_secret_id}"
    ACL_DIR="/run/redis/acl"
    ACL_FILE="$${ACL_DIR}/users.acl"
    NO_RELOAD="false"
    if [ "$${1:-}" = "--no-reload" ]; then
      NO_RELOAD="true"
    fi

    mkdir -p /run/redis "$${ACL_DIR}"
    exec 9>/run/redis/.acl-sync.lock
    flock -w 30 9
    chmod 0750 /run/redis
    chown root:999 "$${ACL_DIR}"
    chmod 0750 "$${ACL_DIR}"

    TMP_ACL=""
    AUTH_ENV=""
    BACKUP_ACL=""
    cleanup() {
      rm -f "$${TMP_ACL:-}" "$${AUTH_ENV:-}" "$${BACKUP_ACL:-}"
    }
    trap cleanup EXIT

    TOKEN="$(curl -fsS --connect-timeout 5 --max-time 15 -H "Metadata-Flavor: Google" \
      "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
      | tr -d '\n\r ' | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')"
    if [ -z "$${TOKEN}" ]; then
      echo "Failed to acquire GCE metadata access token" >&2
      exit 1
    fi

    ACL_B64="$(curl -fsS --connect-timeout 5 --max-time 15 -H "Authorization: Bearer $${TOKEN}" \
      "https://secretmanager.googleapis.com/v1/projects/$${PROJECT_ID}/secrets/$${ACL_SECRET_ID}/versions/latest:access" \
      | tr -d '\n\r ' | sed -n 's/.*"data":"\([^"]*\)".*/\1/p')"
    if [ -z "$${ACL_B64}" ]; then
      echo "Failed to fetch Redis ACL secret from Secret Manager" >&2
      exit 1
    fi

    umask 077
    TMP_ACL="$(mktemp "$${ACL_DIR}/.users.acl.XXXXXX")"
    printf '%s' "$${ACL_B64}" | base64 -d > "$${TMP_ACL}"

    if ! grep -q '^user default off$' "$${TMP_ACL}" || ! grep -q '^user _acl_reloader on ' "$${TMP_ACL}"; then
      echo "Refusing to apply malformed Redis ACL file (missing fail-closed default or reloader user)" >&2
      exit 1
    fi

    NEW_SHA="$(sha256sum "$${TMP_ACL}" | awk '{print $1}')"
    OLD_SHA=""
    if [ -f "$${ACL_FILE}" ]; then
      OLD_SHA="$(sha256sum "$${ACL_FILE}" | awk '{print $1}')"
    fi
    if [ "$${NEW_SHA}" = "$${OLD_SHA}" ]; then
      exit 0
    fi

    CURRENT_PW=""
    if [ -f "$${ACL_FILE}" ]; then
      BACKUP_ACL="$(mktemp /run/redis/.users.acl.backup.XXXXXX)"
      cp -p "$${ACL_FILE}" "$${BACKUP_ACL}"
      CURRENT_PW="$(awk '$1=="user" && $2=="_acl_reloader" { for (i=3;i<=NF;i++) if ($i ~ /^>/) { print substr($i,2); exit } }' "$${ACL_FILE}")"
    fi
    if [ -z "$${CURRENT_PW}" ]; then
      CURRENT_PW="$(awk '$1=="user" && $2=="_acl_reloader" { for (i=3;i<=NF;i++) if ($i ~ /^>/) { print substr($i,2); exit } }' "$${TMP_ACL}")"
    fi

    chown 999:999 "$${TMP_ACL}"
    chmod 0400 "$${TMP_ACL}"
    mv -f "$${TMP_ACL}" "$${ACL_FILE}"
    TMP_ACL=""

    if [ "$${NO_RELOAD}" = "true" ]; then
      exit 0
    fi

    if [ "$(docker inspect -f '{{.State.Running}}' saas-redis 2>/dev/null || true)" = "true" ]; then
      AUTH_ENV="$(mktemp /run/redis/.acl-auth.XXXXXX)"
      chmod 0600 "$${AUTH_ENV}"
      printf 'REDISCLI_AUTH=%s\n' "$${CURRENT_PW}" > "$${AUTH_ENV}"
      if ! docker exec --env-file "$${AUTH_ENV}" saas-redis \
        redis-cli --no-auth-warning --user _acl_reloader ACL LOAD | grep -qx 'OK'; then
        echo "Redis ACL LOAD failed; restoring previous ACL file" >&2
        if [ -n "$${BACKUP_ACL}" ] && [ -f "$${BACKUP_ACL}" ]; then
          chown 999:999 "$${BACKUP_ACL}"
          chmod 0400 "$${BACKUP_ACL}"
          mv -f "$${BACKUP_ACL}" "$${ACL_FILE}"
          BACKUP_ACL=""
        fi
        exit 1
      fi
    fi
  EOF

  # Cloud-init config for Container-Optimized OS:
  # - Syncs /run/redis/acl/users.acl from Secret Manager before startup
  # - Authenticates Docker to Artifact Registry using a short-lived metadata OAuth token (cleaned up via trap)
  # - Runs Redis 7.2 as non-root uid 999 with --read-only, --cap-drop=ALL, --security-opt=no-new-privileges
  cos_start_script = <<-EOF
    #!/bin/bash
    set -euo pipefail

    REGISTRY_HOST="${local.docker_registry_host}"
    DOCKER_IMAGE="${trimspace(var.docker_image)}"

    /bin/bash /etc/saas-redis/sync-acl.sh --no-reload

    DOCKER_AUTH_DIR="$(mktemp -d /run/redis/docker-auth.XXXXXX)"
    chmod 0700 "$${DOCKER_AUTH_DIR}"
    cleanup() {
      rm -rf "$${DOCKER_AUTH_DIR}"
    }
    trap cleanup EXIT

    if ! docker image inspect "$${DOCKER_IMAGE}" >/dev/null 2>&1; then
      TOKEN="$(curl -fsS --connect-timeout 5 --max-time 15 -H "Metadata-Flavor: Google" \
        "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token" \
        | tr -d '\n\r ' | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p')"
      if [ -z "$${TOKEN}" ]; then
        echo "Failed to acquire GCE metadata access token for Docker pull" >&2
        exit 1
      fi
      printf '%s' "$${TOKEN}" | DOCKER_CONFIG="$${DOCKER_AUTH_DIR}" \
        docker login -u oauth2accesstoken --password-stdin "https://$${REGISTRY_HOST}" >/dev/null
      DOCKER_CONFIG="$${DOCKER_AUTH_DIR}" docker pull "$${DOCKER_IMAGE}"
    fi

    rm -rf "$${DOCKER_AUTH_DIR}"
    docker rm -f saas-redis >/dev/null 2>&1 || true

    exec docker run --rm \
      --name saas-redis \
      --user 999:999 \
      --read-only \
      --cap-drop=ALL \
      --security-opt=no-new-privileges:true \
      --memory="${var.container_memory_limit}" \
      --tmpfs /data:rw,noexec,nosuid,size=64m \
      -p 6379:6379 \
      -v /run/redis/acl:/etc/redis/acl:ro \
      "$${DOCKER_IMAGE}" \
      redis-server \
      --aclfile /etc/redis/acl/users.acl \
      --maxmemory "${var.maxmemory}" \
      --maxmemory-policy "${var.maxmemory_policy}" \
      --save "" \
      --appendonly no \
      --protected-mode yes
  EOF

  cos_systemd_unit = <<-EOF
    [Unit]
    Description=SaaS Core Private Redis 7.2 Container
    After=network-online.target docker.service
    Wants=network-online.target
    Requires=docker.service

    [Service]
    Type=simple
    ExecStart=/bin/bash /etc/saas-redis/start.sh
    ExecStop=/usr/bin/docker stop -t 10 saas-redis
    Restart=always
    RestartSec=5

    [Install]
    WantedBy=multi-user.target
  EOF

  cos_acl_sync_service = <<-EOF
    [Unit]
    Description=Sync Redis 7.2 ACLs from Secret Manager (Zero-Downtime ACL LOAD)
    After=saas-redis.service

    [Service]
    Type=oneshot
    TimeoutStartSec=60
    ExecStart=/bin/bash /etc/saas-redis/sync-acl.sh
  EOF

  cos_acl_sync_timer = <<-EOF
    [Unit]
    Description=Periodic Zero-Downtime Redis 7.2 ACL Sync from Secret Manager

    [Timer]
    OnBootSec=2m
    OnUnitActiveSec=${var.acl_sync_interval}
    Unit=saas-redis-acl-sync.service

    [Install]
    WantedBy=timers.target
  EOF

  cos_cloud_init = <<-EOF
    #cloud-config
    write_files:
      - path: /etc/saas-redis/sync-acl.sh
        permissions: "0700"
        owner: root:root
        encoding: b64
        content: ${base64encode(local.cos_acl_sync_script)}
      - path: /etc/saas-redis/start.sh
        permissions: "0700"
        owner: root:root
        encoding: b64
        content: ${base64encode(local.cos_start_script)}
      - path: /etc/systemd/system/saas-redis.service
        permissions: "0644"
        owner: root:root
        encoding: b64
        content: ${base64encode(local.cos_systemd_unit)}
      - path: /etc/systemd/system/saas-redis-acl-sync.service
        permissions: "0644"
        owner: root:root
        encoding: b64
        content: ${base64encode(local.cos_acl_sync_service)}
      - path: /etc/systemd/system/saas-redis-acl-sync.timer
        permissions: "0644"
        owner: root:root
        encoding: b64
        content: ${base64encode(local.cos_acl_sync_timer)}
    runcmd:
      - systemctl daemon-reload
      - systemctl enable --now saas-redis.service
      - systemctl enable --now saas-redis-acl-sync.timer
  EOF

  effective_host = local.is_memorystore ? google_redis_instance.memorystore[0].host : google_compute_address.redis_internal[0].address
  effective_port = local.is_memorystore ? google_redis_instance.memorystore[0].port : 6379

  client_redis_urls = {
    for k, c in local.normalized_clients : k => (
      local.is_memorystore
      ? (
        var.auth_enabled
        ? "redis://:${google_redis_instance.memorystore[0].auth_string}@${local.effective_host}:${local.effective_port}/0"
        : "redis://${local.effective_host}:${local.effective_port}/0"
      )
      : "redis://${c.username}:${random_password.client_password[k].result}@${local.effective_host}:${local.effective_port}/0"
    )
  }
}

# ==============================================================================
# 0. Input Preconditions (Fail-Closed Configuration Guardrails)
# ==============================================================================
resource "terraform_data" "redis_config_guard" {
  lifecycle {
    precondition {
      condition     = !local.is_self_hosted || trimspace(var.subnetwork_id) != ""
      error_message = "subnetwork_id (with Private Google Access) is required when redis_mode = 'self_hosted'."
    }
    precondition {
      condition     = !local.is_self_hosted || trimspace(var.docker_image) != ""
      error_message = "docker_image (Artifact Registry URI for redis:7.2-alpine) is required when redis_mode = 'self_hosted'."
    }
    precondition {
      condition     = length(distinct([for c in values(local.normalized_clients) : c.username])) == length(local.normalized_clients)
      error_message = "Every acl_clients entry must resolve to a distinct Redis ACL username."
    }
    precondition {
      condition     = length(distinct([for c in values(local.normalized_clients) : c.secret_id])) == length(local.normalized_clients)
      error_message = "Every acl_clients entry must specify a distinct Secret Manager secret_id."
    }
  }
}

# ==============================================================================
# 1. Mode A: Managed Cloud Memorystore for Redis 7.2 (Enterprise Prod Default)
# ==============================================================================
resource "google_redis_instance" "memorystore" {
  count = local.is_memorystore ? 1 : 0

  project            = var.project_id
  name               = var.name_prefix
  tier               = var.high_availability_mode ? "STANDARD_HA" : "BASIC"
  memory_size_gb     = local.effective_memory_gb
  region             = var.region
  redis_version      = var.redis_version
  authorized_network = var.vpc_id
  connect_mode       = "PRIVATE_SERVICE_ACCESS"
  auth_enabled       = var.auth_enabled
  labels             = var.labels

  depends_on = [terraform_data.redis_config_guard]
}

# ==============================================================================
# 2. Mode B: Self-Hosted Private-IP COS VM with Per-Client Redis 7.2 ACLs
# ==============================================================================
resource "random_password" "acl_reloader_password" {
  count   = local.is_self_hosted ? 1 : 0
  length  = 40
  special = false
}

resource "random_password" "client_password" {
  for_each = local.is_self_hosted ? local.normalized_clients : {}
  length   = 40
  special  = false
}

resource "google_secret_manager_secret" "acl_file" {
  count     = local.is_self_hosted ? 1 : 0
  project   = var.project_id
  secret_id = local.acl_secret_id

  replication {
    auto {}
  }

  depends_on = [terraform_data.redis_config_guard]
}

resource "google_secret_manager_secret_version" "acl_file" {
  count       = local.is_self_hosted ? 1 : 0
  secret      = google_secret_manager_secret.acl_file[0].id
  secret_data = local.acl_file_content

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_service_account" "redis_vm" {
  count        = local.is_self_hosted ? 1 : 0
  project      = var.project_id
  account_id   = local.vm_sa_account_id
  display_name = "Private Redis VM Runtime Service Account (${var.name_prefix})"

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][-a-z0-9]{4,28}[a-z0-9]$", local.vm_sa_account_id))
      error_message = "Redis VM service account ID '${local.vm_sa_account_id}' must be 6-30 chars matching ^[a-z][-a-z0-9]{4,28}[a-z0-9]$."
    }
  }
}

resource "google_secret_manager_secret_iam_member" "redis_vm_acl_reader" {
  count     = local.is_self_hosted ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.acl_file[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.redis_vm[0].email}"
}

resource "google_artifact_registry_repository_iam_member" "redis_vm_ar_reader" {
  count      = local.is_self_hosted && trimspace(var.docker_registry_repo_name) != "" ? 1 : 0
  project    = var.project_id
  location   = local.effective_ar_location
  repository = trimspace(var.docker_registry_repo_name)
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.redis_vm[0].email}"
}

resource "google_compute_address" "redis_internal" {
  count        = local.is_self_hosted ? 1 : 0
  project      = var.project_id
  name         = "${var.name_prefix}-ip"
  region       = var.region
  address_type = "INTERNAL"
  subnetwork   = var.subnetwork_id

  depends_on = [terraform_data.redis_config_guard]
}

resource "google_compute_firewall" "redis_ingress" {
  count       = local.is_self_hosted ? 1 : 0
  project     = var.project_id
  name        = "${var.name_prefix}-allow-vpc-6379"
  network     = var.vpc_id
  description = "Allow Redis TCP 6379 strictly from authorized Cloud Run Direct VPC Egress CIDRs"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
    ports    = ["6379"]
  }

  source_ranges = var.allowed_source_cidrs
  target_tags   = [local.vm_network_tag]
}

# Redeploy VM ONLY when cloud-init / image / runtime config changes.
# Future acl_clients additions update Secret Manager in-place (create_before_destroy)
# and hot-reload cleanly via `saas-redis-acl-sync.timer` (`redis-cli ACL LOAD`) with 0s downtime.
resource "terraform_data" "redis_vm_redeploy_trigger" {
  count = local.is_self_hosted ? 1 : 0
  input = {
    cloud_init_sha256 = sha256(local.cos_cloud_init)
  }
}

resource "google_compute_instance" "self_hosted" {
  count                     = local.is_self_hosted ? 1 : 0
  project                   = var.project_id
  name                      = var.name_prefix
  machine_type              = var.machine_type
  zone                      = local.effective_zone
  tags                      = [local.vm_network_tag]
  labels                    = var.labels
  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = "cos-cloud/cos-stable"
      size  = var.boot_disk_size_gb
      type  = var.boot_disk_type
    }
  }

  # Private IP ONLY — zero access_config (no external IPv4 cost or internet exposure)
  network_interface {
    subnetwork = var.subnetwork_id
    network_ip = google_compute_address.redis_internal[0].address
  }

  service_account {
    email  = google_service_account.redis_vm[0].email
    scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
    user-data              = local.cos_cloud_init
  }

  lifecycle {
    replace_triggered_by = [terraform_data.redis_vm_redeploy_trigger]
  }

  depends_on = [
    google_secret_manager_secret_version.acl_file,
    google_secret_manager_secret_iam_member.redis_vm_acl_reader,
    google_artifact_registry_repository_iam_member.redis_vm_ar_reader,
    google_compute_firewall.redis_ingress,
  ]
}

# ==============================================================================
# 3. Per-Client Authenticated REDIS_URL Secrets in Secret Manager
# ==============================================================================
resource "google_secret_manager_secret" "client_redis_url" {
  for_each  = local.normalized_clients
  project   = var.project_id
  secret_id = each.value.secret_id

  replication {
    auto {}
  }

  depends_on = [terraform_data.redis_config_guard]
}

resource "google_secret_manager_secret_version" "client_redis_url" {
  for_each    = local.normalized_clients
  secret      = google_secret_manager_secret.client_redis_url[each.key].id
  secret_data = local.client_redis_urls[each.key]

  depends_on = [
    google_redis_instance.memorystore,
    google_compute_instance.self_hosted,
  ]
}
