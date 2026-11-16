# Shared Terraform

Modules for deploying a Guardian service on AWS (ECS Fargate behind an
application load balancer, Postgres on RDS, secrets in Secrets Manager,
alarms to Slack, GitHub OIDC deploy roles), with remote state from the first
apply. Each product keeps a thin root module that wires these modules and adds
what only it has (its environment variables, extra secrets, product alarms,
DNS).

| Path | What it is |
|---|---|
| `bootstrap/` | Root module, once per AWS account: the state bucket and its KMS key |
| `bin/bootstrap-state` | Runs the bootstrap and moves its own state into the bucket it created |
| `bin/tf` | Runs plan and apply for one environment of a stack, with the checks below |
| `modules/kms` | One customer-managed key per stack; every other module requires its ARN |
| `modules/state-backend` | Versioned, KMS-encrypted, TLS-only state bucket with S3-native locking |
| `modules/network` | VPC with public, private and database subnets, NAT, flow logs, endpoints |
| `modules/postgres` | RDS Postgres, its security groups, the `DATABASE_URL` and CA-bundle secrets |
| `modules/service` | ECS cluster, service and task, load balancer, access logs, IAM, autoscaling, secret-backed files, optional metrics sidecar (Prometheus to CloudWatch EMF) |
| `modules/alerting` | Alarm topic, Slack and email, alarms on the load balancer, ECS, RDS, error logs and a missing metrics heartbeat |
| `modules/github-oidc` | A deploy role per GitHub environment, bound to one workflow file and ref |
| `modules/ecr` | Optional private image mirror: immutable tags, scanning, CI-only pushes |
| `examples/service` | A complete stack wiring every module; the template a product copies |

## State

There is no local state, not even for the first apply.

- **One bucket per account**, created by `bin/bootstrap-state`. It is
  versioned, encrypted with its own KMS key (rotated yearly), TLS 1.2+ only,
  and blocks all public access. Previous state versions are kept for 365 days.
  Only the admin roles may delete state versions or change the bucket's
  versioning, lifecycle, encryption or policy, so a leaked deploy credential
  cannot erase history.
- **Locking is S3-native** (`use_lockfile = true`, Terraform 1.10+): a
  conditional write of `<key>.tflock`. There is no DynamoDB table.
- **One key per stack**: `<stack name>/terraform.tfstate`. A deploy role can
  read and write only its own stack's prefix and delete only its lock file.
- **The bootstrap's own state** starts in a temporary directory outside the
  repository and is migrated into the bucket in the same run. The temporary
  copy is deleted only after the migrated object is confirmed in S3.

```bash
# Once per account, with an admin role:
cp terraform/bootstrap/terraform.tfvars.example bootstrap.tfvars   # edit
terraform/bin/bootstrap-state bootstrap.tfvars                     # prints the backend settings
```

## Running a stack

```bash
terraform/bin/tf <stack dir> <env> plan -var image=<repo>@sha256:<digest>
terraform/bin/tf <stack dir> <env> apply      # applies the saved plan, nothing else
```

`<stack dir>/envs/<env>/` holds `backend.tfbackend` and `terraform.tfvars`.
Before anything runs, `bin/tf` refuses:

- credentials for another account than the tfvars `account_id` (the AWS
  provider's `allowed_account_ids` refuses it again inside Terraform);
- a backend key other than `<tfvars name>/terraform.tfstate`, so a typo cannot
  select another stack's state or an empty one (which would plan a duplicate
  stack);
- a backend without `use_lockfile`, `encrypt` or a KMS key ARN;
- a state bucket that is missing or not versioned;
- `apply` without a saved plan, or with a plan older than an hour.

Root modules commit `.terraform.lock.hcl` (for linux and darwin, amd64 and
arm64), so every machine and CI runner uses the same provider builds.

## Deploying an image

Terraform owns the task definition. A deploy is `plan` and `apply` with the new
image digest, from CI, through the environment's deploy role. Nothing changes
the service outside Terraform, so the next apply never reverts a deploy.

- The image must be pinned by digest; a tag is refused.
- The apply waits for the ECS deployment, not for the task count: the count
  belongs to Application Auto Scaling, which raises it after that deployment
  (always so when a service starts from `desired_count = 0`). A deploy
  pipeline should also wait for the expected healthy targets.
- The service waits for steady state, and the deployment circuit breaker rolls
  back a deployment whose tasks never become healthy. The apply fails in that
  case, so CI goes red instead of reporting success.
- `deployment_alarm_names` also rolls back when a listed alarm fires during the
  deployment. The alarms must exist first, so the example turns this on with
  `gate_deployments_on_alarms` after the first apply, and passes only the
  5xx-rate alarm (no-healthy-targets breaches while a first deployment starts).

## GitHub deploy roles

`modules/github-oidc` makes one role per GitHub environment. Its trust policy
accepts only tokens whose subject names the repository, the environment, the
workflow file and an allowed ref:

```
repo:<owner>/<repo>:environment:<env>:job_workflow_ref:<owner>/<repo>/<workflow>@<ref>
```

GitHub builds that subject only after the repository's OIDC subject template
is set once:

```bash
gh api -X PUT repos/<owner>/<repo>/actions/oidc/customization/sub \
  -F use_default=false \
  -f 'include_claim_keys[]=repo' -f 'include_claim_keys[]=context' -f 'include_claim_keys[]=job_workflow_ref'
```

Until it is set, the role refuses every token. Protect each environment in
GitHub (required reviewers, deployment branches): plan and apply run in the
environment's job, because a plan reads the state and the state holds the
database password. There is deliberately no pull-request plan role.

`additional_environments` lets other environments of the same workflow assume
the role, for example an unprotected `<env>-plan` whose job publishes the plan
that the protected `<env>`'s reviewers then approve for the apply job.

The module grants state access and nothing else. `policy_arns` is required and
says what the role may change; `permissions_boundary_arn` caps it.

## What the modules enforce

| Area | Default, and what it takes to change it |
|---|---|
| Encryption | A customer-managed key for state, RDS storage, snapshots, Performance Insights, secrets, logs and the alarm topic; no input accepts "unencrypted". ALB access logs use SSE-S3, the only option ELB supports |
| Database | Multi-AZ, deletion protection, final snapshot, 14-day backups (cannot be 0), changes in the maintenance window, `rds.force_ssl`, TLS 1.2+, scram-sha-256, no egress, database subnets with no route out, logs exported to encrypted groups |
| Database URL | `sslmode=verify-full` against a regional RDS CA bundle the product commits; an init container writes it read-only before the server starts. The secret is pinned to the version the apply wrote |
| Files | `files` writes Secrets Manager values (configuration documents with credentials) to read-only files under `/etc/guardian` or `/run/guardian` before the server starts, through the same init container; values travel only through its environment, paths are restricted to a safe character set |
| Secrets | Recovery window of 7 to 30 days; immediate deletion is refused. A plain environment value that carries credentials in a URL is refused |
| Tasks | Private subnets, no public IP, non-root uid, read-only root filesystem with a writable `/tmp`, all capabilities dropped, an init process, stop timeout longer than the load balancer's drain, ECS Exec off |
| Load balancer | HTTPS only (port 80 redirects), TLS 1.3 policy, invalid headers dropped, strictest desync mitigation, access logs, deletion protection, optional WAF ACL, ingress limited to `ingress_cidrs` or prefix lists (list only the CDN's ranges behind a CDN) |
| IAM | Task and execution roles trust ECS only from this account; the execution role reads only the task's secrets; the task role has nothing unless the product adds it |
| Network | Two or three zones, a NAT per zone (`single_nat_gateway` for throwaway stacks), all-traffic flow logs, the default security group emptied, S3 gateway endpoint |
| Deletion | `prevent_destroy` on the KMS keys and the state bucket. The database and load balancer rely on deletion protection, turned off by an explicit `throwaway` stack or variable |

## Rotating the database password

Bump `password_version` (modules/postgres) and deploy. One apply generates a
new password, changes it on the instance, writes a new version of the URL
secret and, because the service pins that version, rolls out new tasks.

RDS changes the password within seconds of the apply reaching the instance
(whatever `apply_immediately` says), while the new tasks start minutes later.
Until they replace the old ones, the old tasks keep the connections they hold
but cannot open new ones: a task whose pool must grow, a background job that
opens its own connection, or a task that restarts fails.

There is no way back. A rollback (the circuit breaker, or a deployment alarm)
restores the previous task definition, which pins the previous URL secret
version, whose password no longer works: those tasks cannot start and the
apply fails. The same holds if an apply stops after the instance changed but
before the service did. The fix is always forward: apply again, so the
service runs the current secret version.

So: rotate in a quiet period, with the stack's deployment alarms off for that
apply (the coordinator's `gate_deployments_on_alarms = false`), and watch the
target alarms until the deployment completes. A zero-downtime rotation would
need two database users used in turn, which the module does not do yet.

The password is in Terraform state (see Not covered yet), so rotate after
anyone who could read the state bucket leaves, as well as on a schedule.

## Compared with Guardian's `infra/`

These modules started from an audit of Guardian's Terraform at `75435797`. The
main changes:

- **State.** Guardian uses local per-stack state files on one machine, with no
  locking and no backup, and CI changes the service outside Terraform. Here
  state is remote and locked from the first apply, and CI deploys through
  Terraform.
- **Rollback.** A circuit breaker with rollback, and an apply that fails when
  the deployment fails.
- **Deploy roles.** One role per environment, bound to its workflow file and
  ref and scoped to its own state, instead of one role chain that can update
  every stack.
- **Defaults.** Production-safe by default (Multi-AZ, deletion protection,
  secret recovery windows, ECS Exec off, private tasks) instead of relying on
  the stage to turn them on.
- **Provider pins.** Exact provider majors with committed lock files, instead
  of an unbounded Cloudflare version and git-ignored lock files.
- **Credentials.** No credential on a command line; secrets reach Terraform
  through files or `TF_VAR_*`.

Kept from Guardian: the CA-bundle init container, version-pinned secrets,
digest-pinned sidecar images, the TLS 1.3 listener policy and redirect, and
the precondition checks on Fargate sizes.

## Not covered yet

- **The database password is in state.** RDS needs it, and so does the URL
  secret the products read. The state bucket's encryption and access rules
  protect it. Taking it out of state needs the products to read the password
  separately from the URL, so the RDS-managed master secret can be used.
- **RDS Proxy, WAF rules and Cloudflare DNS** stay in the product's root
  module.
- **Alarms on product metrics, their declarations and dashboards** go in each
  product's root module, next to `modules/alerting`.
