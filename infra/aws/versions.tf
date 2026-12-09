terraform {
  # Ephemeral input variables (the deploy role's session, providers.tf) need
  # 1.10+, the s3 backend's use_lockfile too; CI pins the exact version
  # (TERRAFORM_VERSION in .github/workflows/ci.yml).
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    # The custom domains' records and their certificate validation records in
    # the bonanaaaaaa.dev Cloudflare zone (domains.tf).
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.28"
    }
  }

  # The same R2 bucket as infra/, under its own key (the deploy job passes
  # it to scripts/backend-init.sh). R2 needs these s3 backend settings; the R2
  # key pair comes from AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY, which is
  # why the AWS provider takes the deploy role's session from variables
  # instead (providers.tf).
  backend "s3" {
    use_path_style              = true
    use_lockfile                = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }
}
