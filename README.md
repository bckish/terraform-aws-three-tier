# Terraform AWS Three-Tier Foundation

Independent reusable AWS infrastructure module for a private FinTech-style lab. It creates a VPC design across two availability zones with web, application and data tiers, private route associations, encrypted/versioned S3 artifact storage with public access blocked, and an immutable ECR repository with image scanning configured.

```mermaid
flowchart TB
  T[Terraform foundation] --> V[VPC /16]
  V --> W[Web tier: two private subnets]
  V --> A[App tier: two private subnets]
  V --> D[Data tier: two private subnets]
  T --> S[Private artifact storage]
  T --> R[Image registry]
```

The root requires an explicit environment (`dev`, `qa` or `prod`), project slug, IPv4 CIDR and two distinct availability zones. Names and tags include the environment. Separate AWS accounts, backends and non-overlapping CIDRs are needed for true account isolation.

## No-cloud local validation

```bash
terraform fmt -check -recursive
terraform init -backend=false -input=false
terraform validate
terraform test
```

Verified 26 November 2026: AWS provider 5.100.0, all three mocked plan tests passed, including six distinct private subnets, public storage block, immutable registry, environment tags, and negative input validation. No AWS credentials, real plans or applies were used.

## Optional static frontend CDN

The `enable_frontend_cdn` variable defaults to `false`. When explicitly enabled, the additional module models a dedicated encrypted, versioned S3 frontend bucket with public access blocked, CloudFront Origin Access Control signing and a distribution-scoped S3 read policy. Viewers are redirected to HTTPS; only GET/HEAD are allowed. Minimum/default TTL are zero so an HTML `Cache-Control: no-cache` response can revalidate while versioned assets can supply long cache lifetimes. No application data, API traffic or private artifact bucket is exposed through the CDN.

Verified 29 November 2026: all five Terraform mock tests passed, including the three original foundation checks, CDN disabled-by-default and private signed origin/HTTPS/cache constraints. No real AWS plan, deployment, upload or CDN response was tested. CloudFront is billable if enabled and applied; obtain separate approval before deployment.

## Optional managed MySQL design

The `enable_managed_database` variable defaults to `false`. When enabled, the separate module models an RDS MySQL 8.4 multi-AZ database in the two data-tier subnets, encrypted gp3 storage, AWS-managed master credentials, required secure transport, app-tier-only TCP ingress, seven-day backups, deletion protection and a final snapshot. It does not expose credentials or make the database public. Multi-AZ compute, storage, Secrets Manager and snapshots can be billable if applied; no apply is included.

Verified 29 November 2026: Terraform formatting, validation and all seven mocked plan tests passed, including the five existing tests and new default-off/private database checks. AWS service availability, actual RDS connectivity, TLS sessions, failover and regional instance support were not tested.

The baseline deliberately has no external VPC routing, NAT, load balancer, compute or EKS infrastructure. Optional compute and storage modules below remain disabled by default. New live infrastructure requires separate design and cost approval. S3, ECR and CloudFront are AWS services, not placed inside the VPC by this module.

## Optional managed Valkey and Kafka designs

`enable_managed_valkey` and `enable_managed_msk` both default to `false`. The Valkey module models a two-node encrypted cache with multi-AZ failover, TLS required, an IAM-authenticated user restricted to checkout keys and a private app-tier security group. The managed Kafka module models two private MSK brokers with TLS, IAM client authentication, public access disabled and app-tier-only TCP 9098 ingress. At-rest MSK encryption uses the service-managed KMS default. No credentials are embedded; workload IAM permissions and token refresh are separate implementation steps.

Verified 29 November 2026: all ten mocked Terraform plan tests passed, including independent default-off, cache encryption/authentication and stream network/authentication checks. The provider marks the Valkey authentication controls output sensitive. Neither AWS service was contacted or deployed; engine/instance availability, actual TLS, failover, broker replication, quotas and pricing require a separately approved real plan. See [ElastiCache IAM authentication](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/auth-iam.html) and [MSK Terraform resource](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/msk_cluster).

## Optional private EC2 / internal ALB and EFS

`enable_private_compute` defaults to false. When enabled, it requires a verified regional pre-baked AMI and an approved ACM certificate ARN. The module models an internal HTTPS application load balancer in the two web subnets, app-tier instance targets with `/healthz` checks on port 8080, no SSH/public IP, IMDSv2, encrypted gp3 disks and bounded ASG capacity: dev 1–1, QA 1–2, prod 2–3 instances. The AMI must already contain an application and match the x86 instance/root-device contract; there is no bootstrap or external network egress in the design. HTTPS terminates at the ALB; internal target traffic is HTTP in this illustrative module.

`enable_managed_efs` defaults to false and requires an approved workload IAM role ARN. The module models encrypted EFS with two private mount targets, app-tier-only NFS port 2049 ingress, access point `/checkout` using UID/GID 10001 and a file-system policy denying non-TLS access. The scoped role may mount/write through that access point; workload IAM identity policy and a TLS/IAM mount client are required separately.

Verified 30 November 2026: all fourteen mocked Terraform tests passed, including the prior ten, default-off checks, private QA/prod compute capacity, HTTPS/IMDSv2/disk controls and encrypted EFS mount/access-point constraints. Fictional AMI, certificate and role inputs in tests are not deployable references. No AWS plan, actual load balancer, instance, file-system mount, failover or service billing was tested. An actual apply could incur charges and is outside this lab.

### Local shared-storage permissions substitute

```bash
bash shared-storage/verify.sh
```

An isolated Compose project creates a named volume with POSIX owner UID/GID 10001 and directory mode `0750`. One non-root container writes a synthetic file, another read-only container with the same UID verifies its SHA-256, and an unrelated UID is denied. Verified 30 November 2026: all three access and content checks passed; temporary containers and the named volume were removed. This is a same-machine Docker volume demonstration, not an actual EFS/NFS mount, network filesystem, Kubernetes RWX storage or IAM/TLS verification.

## Optional QA/prod directory identities and private OpenSearch Serverless

The `identity_config` object defaults to `null`. When supplied, the module models an existing IAM Identity Center instance and Identity Store with separate QA and production group assignments targeting distinct account IDs. Directory users belong to exactly one environment group; permission sets contain six explicitly enumerated read operations and a one-hour session duration. No IAM access keys, passwords, organizations or AWS accounts are created by the module. The mock inputs are fictional; a real identity source, user onboarding, MFA, approval and account boundaries require separate validation. Existing external directories should be managed through their authorized identity-provisioning workflow rather than creating duplicate users.

The `search_role_arn` defaults to `null`. When supplied, a SEARCH collection is modeled with standby replicas, encryption using an AWS-owned key, a private VPC endpoint in the data subnets, HTTPS access from the application tier and no public or dashboard access. The data policy grants one explicit workload role read/write/create/describe permissions only for the checkout index pattern, with no index deletion. The role still requires an independently reviewed IAM identity policy for the data API. Collection capacity, DNS, endpoint reachability, real service compatibility and costs are unverified; all resources are disabled by default.

Verified 30 November 2026: all nineteen mock-only plan tests passed, including default-off behavior, actual group-membership wiring and distinct account assignments using fictional IDs, six-action permission sets, bounded sessions, duplicate-account rejection, private encrypted search, role/index scoping and wildcard-principal rejection. No AWS API, provider credentials, cloud resource or actual account was used. See [IAM Identity Center](https://docs.aws.amazon.com/singlesignon/latest/userguide/what-is.html) and [OpenSearch Serverless security](https://docs.aws.amazon.com/opensearch-service/latest/developerguide/serverless-security.html).

## Optional MLflow PostgreSQL metadata database

`enable_ml_metadata` defaults to `false`. The dedicated PostgreSQL 16 module models a Multi-AZ private RDS instance with encrypted gp3 storage, bounded storage autoscaling, managed master credentials, seven-day backup retention, deletion protection and a required final snapshot. Only the two application subnet CIDRs can reach TCP 5432. The parameter group requires TLS; production clients must verify the RDS CA and use a separate least-privilege database login instead of the master account. No master secret is exposed as an output. See [RDS PostgreSQL TLS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Concepts.General.SSL.html).

Verified 30 November 2026: formatting, validation and all 21 mocked plan tests passed. The two new tests exercise default-off behavior and the private PostgreSQL network, credential, backup, encryption and TLS design. No real AWS provider API, live RDS, actual TLS session, failover or production cost was tested. A local PostgreSQL/MLflow replica continuity test is available in [Fundamentals-of-MLOps](https://github.com/bckish/Fundamentals-of-MLOps).
