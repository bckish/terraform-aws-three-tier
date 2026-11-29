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

This foundation deliberately has no external VPC routing, NAT, load balancer, compute, EKS, managed database or secret infrastructure. Those require separate design and cost approval. S3, ECR and CloudFront are AWS services, not placed inside the VPC by this module.
