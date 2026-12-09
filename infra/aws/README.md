# Infrastructure on AWS

Terraform for lmwn's prod AWS account, and the scripts CI runs to deploy it. It runs beside [`infra/`](../README.md) (Google Cloud) until the cut-over below, on its own `-aws` subdomains:

- Web app: https://hidden-gems-aws.bonanaaaaaa.dev (S3 + CloudFront)
- Gateway: https://api-hidden-gems-aws.bonanaaaaaa.dev (Lambda behind API Gateway and CloudFront)
- Storybook: https://storybook-hidden-gems-aws.bonanaaaaaa.dev (S3 + CloudFront)

## Who provides what

[repo-management](https://github.com/bonanaaaaaa-org/repo-management) (`aws` block of lmwn in `terraform/vars/repositories.tfvars`) provides:

- lmwn's own AWS account, created under the organization, deploying to `ap-southeast-7` (Bangkok). It's an opt-in region: repo-management's bootstrap enables it in the account;
- in the management account, the role `AWS_ROLE_ARN`, which GitHub OIDC grants only to a job that declares `environment: prod`, and which can assume exactly one role: `GitHubDeploy-prod` in lmwn's account (`AWS_WORKLOAD_ROLE_ARN`). That role has PowerUserAccess, plus IAM only for roles under `/app/` that carry the `GitHubDeployBoundary` permissions boundary;
- the prod environment variables `AWS_ROLE_ARN`, `AWS_WORKLOAD_ROLE_ARN`, `AWS_REGION` and `AWS_ACCOUNT_ID`, beside the GCP and `TF_STATE_*` ones and the `CLOUDFLARE_API_TOKEN` secret that [`infra/`](../README.md) already uses.

This directory defines the rest, as one root module applied to prod:

| File | What |
|---|---|
| `main.tf` | Names, tags, URLs, CORS origins, the permissions boundary's ARN |
| `ecr.tf` | ECR repository `lmwn/api`, immutable tags, keeps the 5 newest images |
| `lambda.tf` | The function `lmwn-api`, its role (`/app/`, with the boundary, logs only), log group, and the API Gateway HTTP API that invokes it |
| `hosting.tf` | Private S3 buckets for the web app and the Storybook, readable only by their own distribution |
| `cloudfront.tf` | The three distributions, the SPA rewrite (`spa-rewrite.js`), header policies, the API's cache policy |
| `domains.tf` | One ACM certificate (us-east-1) for the three domains, its validation records and the CNAMEs in Cloudflare |
| `env/prod.tfvars` | The domains and zone |
| `tests/` | `terraform test` with mock providers: what prod plans, without cloud access |
| `scripts/` | `ensure-registry.sh`, `build-image.sh`, `apply.sh`, `deploy-static.sh` (state init and the smoke test are `infra/scripts/`'s) |

## Lambda: the gateway and the data server in one image

Lambda runs one image per function and has no sidecars, so [`api-gateway/lambda.Dockerfile`](../../api-gateway/lambda.Dockerfile) holds both programs. Its entrypoint, [`api-gateway/lambda/start.sh`](../../api-gateway/lambda/start.sh), starts the data server, waits until `:8888`, `:9999` and `:7777` accept connections (Cloud Run's sidecar startup probe), then runs the gateway on `:8080`. The [Lambda Web Adapter](https://github.com/awslabs/aws-lambda-web-adapter) extension turns each invocation into an HTTP request to it once `GET /health` answers.

- **x86_64:** the data server's MongoDB has no Debian arm64 build. Everything in the image is Debian bookworm, which is the mongod build mongodb-memory-server picks, and the Python virtualenv must use the same glibc.
- **Read-only filesystem:** Lambda can write only to `/tmp`, where mongod keeps its data files (`HOME` and `TMPDIR` are `/tmp`). The mongod binary is downloaded when the image is built.
- **Cold starts:** each execution environment seeds its own copy of the sample data, as each Cloud Run instance does: a few seconds. `AWS_LWA_ASYNC_INIT` finishes a start that runs past Lambda's 10 s init limit inside the first request, instead of Lambda restarting it. The 30 s timeout bounds both.
- **Size:** 2048 MB, which gives Lambda's CPU share of a little over one vCPU. `lambda_memory_mb` changes it. `lambda_reserved_concurrency` caps concurrent environments once the account's concurrency limit is above 10.
- **Settings:** as on Cloud Run: the data server's URLs on `localhost`, `PUBLIC_BASE_URL` set to the API domain (photos are served from the gateway's own `/photos` route), and `CORS_ALLOWED_ORIGINS` set to the web domain and the web distribution's `cloudfront.net` name.

Check the image locally the way Lambda runs it, read-only and as a non-root user:

```sh
docker build --platform linux/amd64 -f api-gateway/lambda.Dockerfile -t api-lambda .
docker run --rm -p 8080:8080 --user 1051:1051 --read-only --tmpfs /tmp \
  -e PUBLIC_BASE_URL=http://localhost:8080 api-lambda
curl localhost:8080/guides   # photo URLs on http://localhost:8080/photos/...
```

## CloudFront

- **API:** the origin is an API Gateway HTTP API that passes every request to the function. Lambda function URLs, which CloudFront can sign requests to, don't exist in `ap-southeast-7`. CloudFront can't sign requests to an HTTP API, so its `execute-api` address answers directly too. The data is public, and the stage is throttled (`api_throttle_rate`, `api_throttle_burst`: 50 requests a second, bursts of 100) to cap what bypassing the cache can cost. The distribution caches what the gateway allows: Guides send `Cache-Control: public, max-age=60`, and photos are cached too. The cache key includes `Origin`, so a CORS answer for one origin is never served to another. Caching also spares the function cold starts.
- **Web app:** `spa-rewrite.js` gives every path whose last segment has no file extension (`/`, `/guides/<id>`) `/index.html`. File paths are served as they are, so a missing `/assets/` file is still a 404. One difference from Firebase, which rewrites only when no file matches: a missing non-asset file such as `/missing.png` is a 404 here, not the SPA. The bucket policy grants `s3:ListBucket`, so a missing file is a 404 and not a 403.
- **Headers:** `deploy-static.sh` sets `Cache-Control` on each file: `immutable` under `/assets/`, `no-cache` everywhere else, including `sw.js` and `manifest.webmanifest`, which is uploaded as `application/manifest+json`. Response header policies add `nosniff` and `Referrer-Policy`, plus `X-Robots-Tag: noindex, nofollow` on the Storybook. That covers everything `web/firebase.json` gives Firebase Hosting.
- **Old assets stay:** the upload never deletes under `/assets/`, so a page or service worker still holding the previous release can load its files.

## Custom domains

One ACM certificate in `us-east-1` covers the three domains. Terraform creates its validation records and a CNAME per domain to its distribution in the Cloudflare zone, all DNS only. The certificate is issued before CloudFront serves the domain, so a new domain serves HTTPS as soon as its CNAME exists; that matters because `.dev` is HTTPS only. There is no "domain ready" wait like the one on Google's side.

`api_domain` is required. The function's `PUBLIC_BASE_URL` and the web build's `VITE_API_BASE_URL` have to be known before the apply, and a `cloudfront.net` name isn't known until the distribution exists, which itself needs the function. Requiring the domain breaks that cycle.

## Pipeline (`.github/workflows/ci.yml`)

- **Pull requests:** Infrastructure checks also run `terraform validate` and `test` here, and shellcheck these scripts and `start.sh`.
- **Push to `main`:** **Deploy AWS** runs only when the repository variable `DEPLOY_AWS` is `true`, after Infrastructure checks only (not Verify or E2E, for now). It:
  1. stops if `main` has moved on, and checks that repo-management's variables are in the prod environment;
  2. installs and builds the web app (against `api_domain` in `env/prod.tfvars`) and the Storybook, before any credential exists in the job;
  3. assumes `AWS_ROLE_ARN` through GitHub OIDC, then chains to `AWS_WORKLOAD_ROLE_ARN`. The action reads the first session from the environment for the chained call, so the job blanks it right after, because the state backend reads `AWS_ACCESS_KEY_ID` for the R2 key pair. The Terraform steps get the workload session through the ephemeral variables `TF_VAR_aws_*`, which never reach the saved plan or the state; the image and upload steps get it as `AWS_*`;
  4. initialises Terraform on the R2 state under `lmwn/prod/aws/terraform.tfstate`, makes sure the ECR repository exists, builds and pushes the image (skipped if the commit's tag is already there), then plans and applies;
  5. uploads both sites and invalidates their distributions;
  6. runs `infra/scripts/smoke-test.sh` and the Playwright suite against the AWS domains, with no credentials.

A re-run for the same commit plans no changes.

## First deploy

1. Raise the AWS organization's account quota (it was full when lmwn first asked), then merge repo-management's `aws` block for lmwn. Its apply creates the account and the roles, and puts the variables in lmwn's prod environment.
2. Set the repository variable `DEPLOY_AWS` to `true` (Settings → Secrets and variables → Actions → Variables) and re-run CI on `main`, or push.
3. The first apply waits for ACM to validate the certificate, usually a few minutes, then creates the distributions, which take several minutes more.

## Changing region

The region is the `region` in lmwn's `aws` block in repo-management, published as `AWS_REGION`. Every regional resource (the function, its log group, the ECR repository, the buckets) sets `region = var.region`, so the next Deploy AWS after a change deletes them in the old region and creates them in the new one. The API and the sites are down between the two. CloudFront, the certificate and the IAM role are global and stay.

A new account can take hours to make a service usable in an opt-in region. Until it does, the apply fails with errors such as `SubscriptionRequiredException`; re-run the job later.

## Cut-over

A name can't have a CNAME beside other records, and `infra/` holds the real names' A and TXT records. So the move takes two merges:

1. In `infra/env/prod.tfvars`, set `web_domain`, `api_domain` and `storybook_domain` to `""`. Deploy prod then removes the Google domains and their records. The real names stop serving until step 2.
2. In `infra/aws/env/prod.tfvars`, set the three domains to the real names. Deploy AWS replaces the certificate (`create_before_destroy`) and points the names at CloudFront.
3. Once it's settled, destroy the GCP stack, remove Deploy prod and `infra/`'s Google files, remove the `gcp` block in repo-management, and update the root README's URLs and architecture.

## Running Terraform locally

Without credentials:

```sh
terraform -chdir=infra/aws init -backend=false && terraform -chdir=infra/aws validate && terraform -chdir=infra/aws test
terraform fmt -check -recursive infra
```

Never apply prod from a laptop: the deploy job applies it.

## Cost (about $0 a month at demo traffic)

- **Lambda:** 1M requests and 400,000 GB-seconds a month are free. At 2 GB that's about 55 hours of compute, and CloudFront's caching takes most repeat requests.
- **API Gateway:** HTTP APIs cost $1 per million requests after the first year's free million a month, and CloudFront answers cached requests without reaching it.
- **CloudFront:** the always-free tier is 1 TB of transfer and 10M requests a month. The CloudFront Function's 2M free invocations cover the web app's requests.
- **S3, ECR, ACM:** a few MB in S3, five images in ECR (500 MB free for the first year, then about $0.10/GB-month), and the public certificate is free.
- **CloudWatch Logs:** 5 GB of ingestion free; the logs are kept for 14 days.
