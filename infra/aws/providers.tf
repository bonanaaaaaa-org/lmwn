# The state backend reads AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY, which in
# the deploy job hold the R2 key pair. So the AWS provider gets the deploy
# role's short-lived session (from GitHub OIDC, aws-actions/configure-aws-
# credentials) through ephemeral variables instead: never written to the plan
# or the state. Left null (locally, in terraform test), the provider uses the
# usual credential chain.
locals {
  aws_credentials = {
    access_key = var.aws_access_key_id
    secret_key = var.aws_secret_access_key
    token      = var.aws_session_token
  }
}

provider "aws" {
  region     = var.region
  access_key = local.aws_credentials.access_key
  secret_key = local.aws_credentials.secret_key
  token      = local.aws_credentials.token

  default_tags {
    tags = local.tags
  }
}

# CloudFront takes certificates from us-east-1 only (certs.tf).
provider "aws" {
  alias      = "us_east_1"
  region     = "us-east-1"
  access_key = local.aws_credentials.access_key
  secret_key = local.aws_credentials.secret_key
  token      = local.aws_credentials.token

  default_tags {
    tags = local.tags
  }
}

# The token comes from CLOUDFLARE_API_TOKEN (DNS records of bonanaaaaaa.dev
# and nothing else).
provider "cloudflare" {}
