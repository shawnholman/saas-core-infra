# External Customer GCP Starter (`shawnholman/saas-core-infra` @ `infra-v0.13.0`)

Turnkey single-stack Terraform blueprint for deploying a host application backed by **SaaS Core** into **your own Google Cloud project** — with zero access to the private SaaS Core repository or vendor GCP project.

## Cost Tiers

| Preset | `enable_cloud_sql` | Estimated Idle Cost | Best For |
| :--- | :--- | :--- | :--- |
| **Serverless (`$0/mo`)** | `false` (default) | **`$0/mo`** (Cloud Run scale-to-zero + external Neon / Supabase Postgres) | Prototyping, indie launches, side projects |
| **Starter (`~$10/mo`)** | `true` (`db-f1-micro`, 10 GB, PITR off) | `~$10/mo` | Early staging & low-traffic production inside your VPC |
| **Production (`~$55/mo`)** | `true` (`db-custom-1-3840`, 20 GB SSD, 7d PITR, deletion protection) | `~$55/mo` | Commercial B2B workloads with Private-IP PostgreSQL 16 |

## Phase 1 — Bootstrap Your GCP Project (`*.run.app`)

1. Authenticate to your GCP project (`gcloud auth application-default login` and `gcloud config set project <your-project-id>`).
2. Copy `terraform.tfvars.example` → `terraform.tfvars` and set `project_id`, `app_name`, `site_id`, `github_owner`, `github_repository`, and `control_plane_url_by_env` (leave `domains_by_env = {}` on first apply).
3. Apply:
   ```bash
   terraform init
   terraform apply
   ```
4. Upload runtime secret values shown in `terraform output secret_ids`:
   - `INTERNAL_WORKER_SHARED_SECRET` (staging from `saas_issue_worker_secret` / Console; prod from Console `/sites/:siteId/secrets`).
   - `EXTERNAL_DATABASE_URL` (only when `enable_cloud_sql = false`, e.g. your Neon/Supabase connection string; mounted into containers as `DATABASE_URL` so upgrading to Cloud SQL never collides on Secret Manager IDs).
5. Copy `terraform output github_actions_wif_config` into your GitHub repository **Settings → Secrets and variables → Actions → Variables**, and create `staging` and `production` (with required reviewers) GitHub Environments.

## Phase 2 — Map Your Own Custom Domain (`$0/mo` Google-Managed TLS)

1. Verify root domain ownership under the GCP user/SA running Terraform (one-time per domain):
   ```bash
   gcloud domains verify myapp.com
   ```
   *(Ensure your `region` is one of the 10 GCP regions supporting Cloud Run Domain Mappings: `us-east1`, `us-east4`, `us-central1`, `us-west1`, `europe-west1`, `europe-west4`, `europe-north1`, `asia-east1`, `asia-northeast1`, `asia-southeast1`.)*
2. Set `domains_by_env = { staging = "staging.myapp.com", prod = "app.myapp.com" }` in `terraform.tfvars` and run `terraform apply`.
3. Inspect `terraform output domain_mapping_records`:
   - **Subdomains (`app.myapp.com`):** Create the returned `CNAME` record (`ghs.googlehosted.com.`).
   - **Apex domains (`myapp.com`):** Create all returned `A` and `AAAA` records (or if your zone lives in GCP Cloud DNS, run `terraform apply -target=module.app` first so `domain_mapping_records` are known, then uncomment `variable "cloud_dns_managed_zone"` in `variables.tf` and the `google_dns_record_set` block in `main.tf` and run `terraform apply`).
4. Finish auth bindings so Google OAuth, Passkeys, and CORS work on your custom domain:
   - Update `frontend_base_url` / `backend_base_url` in SaaS Core (`staging` via `saas_apply_env_config`, `production` in Console).
   - Add your domain to **Authorized Domains** on the hosted SaaS Core Control Plane's Firebase Identity Platform project (contact your SaaS Core platform operator if you do not directly administer the Control Plane Firebase project).
   - Set `webauthn_rp_id` to your custom domain when Passkeys are enabled.

## GitHub Actions Workflows (`pr-check.yml` & `deploy.yml`)

### `.github/workflows/pr-check.yml` (Zero GCP Secrets Required)
```yaml
name: PR Check

on:
  pull_request:
    branches: [main]

permissions:
  contents: read

jobs:
  verify:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: actions/setup-python@v6
        with:
          python-version: "3.11"
          cache: "pip"
      - name: Run Backend Tests & Design System Lint
        run: |
          python -m pip install -r backend/requirements.txt pytest ruff
          pytest backend/tests -v
          saas-ds lint frontend/src
      - uses: actions/setup-node@v7
        with:
          node-version: "22"
          cache: "npm"
          cache-dependency-path: frontend/package-lock.json
      - name: Build Frontend
        working-directory: frontend
        run: |
          npm ci --no-audit --no-fund
          npm run build
```

### `.github/workflows/deploy.yml`
```yaml
name: Deploy

on:
  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      skip_prod_promotion:
        description: "Deploy staging only"
        required: false
        default: false
        type: boolean

permissions:
  contents: read
  id-token: write

jobs:
  build:
    uses: shawnholman/saas-core-infra/.github/workflows/reusable-build-image.yml@infra-v0.13.0
    with:
      image_name: "my-saas-app"
      gar_repository: "${{ vars.GAR_REPOSITORY }}"
      gcp_region: ${{ vars.GCP_REGION || 'us-east1' }}
      workload_identity_provider: ${{ vars.GCP_WORKLOAD_IDENTITY_PROVIDER }}
      service_account: ${{ vars.GCP_DEPLOYER_SERVICE_ACCOUNT }}
      context: "."
      dockerfile: "Dockerfile"
      pass_gcp_token_secret: false
      extra_tags: "staging-latest"

  deploy-staging:
    needs: [build]
    uses: shawnholman/saas-core-infra/.github/workflows/reusable-deploy-stage.yml@infra-v0.13.0
    with:
      environment_name: "staging"
      gcp_project_id: ${{ vars.GCP_PROJECT_ID }}
      gcp_region: ${{ vars.GCP_REGION || 'us-east1' }}
      workload_identity_provider: ${{ vars.GCP_WORKLOAD_IDENTITY_PROVIDER }}
      service_account: ${{ vars.GCP_DEPLOYER_SERVICE_ACCOUNT }}
      images_json: ${{ format('{{"api":"{0}"}}', needs.build.outputs.image_ref) }}
      targets_json: >-
        [
          {"kind": "job", "name": "my-saas-app-migrate-staging", "image_key": "api", "execute": true},
          {"kind": "service", "name": "my-saas-app-api-staging", "image_key": "api", "primary": true, "smoke_checks": [{"path": "/api/health", "expected_status": 200}]}
        ]

  deploy-production:
    needs: [build, deploy-staging]
    if: ${{ github.event_name != 'workflow_dispatch' || inputs.skip_prod_promotion != true }}
    uses: shawnholman/saas-core-infra/.github/workflows/reusable-deploy-stage.yml@infra-v0.13.0
    with:
      environment_name: "production"
      gcp_project_id: ${{ vars.GCP_PROJECT_ID }}
      gcp_region: ${{ vars.GCP_REGION || 'us-east1' }}
      workload_identity_provider: ${{ vars.GCP_WORKLOAD_IDENTITY_PROVIDER }}
      service_account: ${{ vars.GCP_DEPLOYER_SERVICE_ACCOUNT }}
      images_json: ${{ format('{{"api":"{0}"}}', needs.build.outputs.image_ref) }}
      targets_json: >-
        [
          {"kind": "job", "name": "my-saas-app-migrate-prod", "image_key": "api", "execute": true},
          {"kind": "service", "name": "my-saas-app-api-prod", "image_key": "api", "primary": true, "smoke_checks": [{"path": "/api/health", "expected_status": 200}]}
        ]
```

## Migrating State to GCS (Recommended Before Team Growth)

Create a versioned bucket (`gcloud storage buckets create gs://<your-project>-tfstate --location=<region> --uniform-bucket-level-access --public-access-prevention && gcloud storage buckets update gs://<your-project>-tfstate --versioning`), uncomment `backend "gcs"` in `main.tf`, and run `terraform init -migrate-state`.
