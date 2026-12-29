# SaaS Core Public Infrastructure & CI/CD Kit (`infra-v0.13.0`)

Turnkey, product-agnostic Google Cloud Terraform modules and reusable GitHub Actions
workflows for deploying host applications backed by **SaaS Core** into your own GCP project.

- **Current pinned release:** `infra-v0.13.0` (source: `deploy/INFRA_VERSION`)
- **External starter blueprint:** [`deploy/terraform/examples/external_customer_app/`](deploy/terraform/examples/external_customer_app/README.md)
- **License:** MIT ([`LICENSE`](LICENSE))

## Reusable Terraform Modules (6)

| Module | Pinned Git Source |
| :--- | :--- |
| `saas_gcp_app` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_app?ref=infra-v0.13.0` |
| `saas_gcp_context` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_context?ref=infra-v0.13.0` |
| `saas_gcp_foundation` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_foundation?ref=infra-v0.13.0` |
| `saas_gcp_monitoring` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_monitoring?ref=infra-v0.13.0` |
| `saas_gcp_redis` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_redis?ref=infra-v0.13.0` |
| `saas_gcp_secrets` | `git::https://github.com/shawnholman/saas-core-infra.git//deploy/terraform/modules/saas_gcp_secrets?ref=infra-v0.13.0` |

## Reusable GitHub Actions Workflows (4)

| Workflow | Pinned `uses:` Ref |
| :--- | :--- |
| `reusable-build-image.yml` | `shawnholman/saas-core-infra/.github/workflows/reusable-build-image.yml@infra-v0.13.0` |
| `reusable-deploy-stage.yml` | `shawnholman/saas-core-infra/.github/workflows/reusable-deploy-stage.yml@infra-v0.13.0` |
| `reusable-record-release.yml` | `shawnholman/saas-core-infra/.github/workflows/reusable-record-release.yml@infra-v0.13.0` |
| `reusable-resolve-images.yml` | `shawnholman/saas-core-infra/.github/workflows/reusable-resolve-images.yml@infra-v0.13.0` |

## Reusable Composite Actions (1)

| Action | Pinned `uses:` Ref |
| :--- | :--- |
| `check-existing-sha` | `shawnholman/saas-core-infra/.github/actions/check-existing-sha@infra-v0.13.0` |

## Quickstart (Your Own GCP Project)

1. Copy [`deploy/terraform/examples/external_customer_app/`](deploy/terraform/examples/external_customer_app/) into your application repository under `deploy/terraform/`.
2. Pick a cost tier in `terraform.tfvars` (`$0/mo` Serverless with external Postgres, `~$10/mo` Starter Cloud SQL, or `~$55/mo` Production Cloud SQL).
3. Run `terraform init && terraform apply`, copy `terraform output github_actions_wif_config` into GitHub repository variables, and trigger the `Deploy Release` workflow (`workflow_dispatch`).
