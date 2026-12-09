# lmwn on AWS: the gateway and the provided data server in one Lambda function
# (lambda.tf), the web app and the Storybook as static files in S3 (hosting.tf),
# and CloudFront in front of all three on custom domains (cloudfront.tf,
# domains.tf). It runs beside infra/ (Google Cloud) until the cut-over
# (infra/aws/README.md).

locals {
  name = "lmwn"

  tags = {
    app        = local.name
    managed-by = "terraform"
    repository = "bonanaaaaaa-org/lmwn"
  }

  api_url       = "https://${var.api_domain}"
  web_url       = "https://${var.web_domain}"
  storybook_url = "https://${var.storybook_domain}"

  # The ceiling repo-management plants in the account for every role its
  # deploy roles create.
  permissions_boundary_arn = "arn:aws:iam::${data.aws_caller_identity.this.account_id}:policy/GitHubDeployBoundary"

  # Browsers may call the gateway only from the web app: its domain, and its
  # cloudfront.net name, which serves the same release (useful before the
  # domain's DNS has spread, and harmless after).
  cors_allowed_origins = [
    local.web_url,
    "https://${aws_cloudfront_distribution.web.domain_name}",
  ]
}

data "aws_caller_identity" "this" {}

# Every regional resource sets region = var.region (ecr.tf, hosting.tf,
# lambda.tf). The provider keeps each resource's region in state, so with the
# provider's region alone a new AWS_REGION would leave the existing resources
# where they are; set on the resource, a change replaces them in the new region.
# CloudFront, its certificate (us-east-1) and the IAM role are global.
