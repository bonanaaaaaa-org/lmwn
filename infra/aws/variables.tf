# The region comes from the prod GitHub environment's AWS_REGION
# (TF_VAR_region), the image from the deploy job (TF_VAR_api_image), the
# deploy role's session from configure-aws-credentials (TF_VAR_aws_*), the
# rest from env/prod.tfvars.

variable "region" {
  description = "Region of the Lambda function, its ECR repository and the S3 buckets (AWS_REGION). CloudFront and its certificate are global (us-east-1)."
  type        = string
  default     = "ap-southeast-7"

  validation {
    condition     = can(regex("^[a-z]{2}(-[a-z]+)+-[0-9]$", var.region))
    error_message = "region must be an AWS region such as ap-southeast-7."
  }
}

variable "api_image" {
  description = "The image the Lambda function runs (api-gateway/lambda.Dockerfile): <account>.dkr.ecr.<region>.amazonaws.com/lmwn/api:<commit>. Must be in this account's ECR, in var.region."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/[a-z0-9._/-]+(:[A-Za-z0-9._-]+|@sha256:[0-9a-f]{64})$", var.api_image))
    error_message = "api_image must be an ECR image reference with a tag or digest."
  }
}

variable "web_domain" {
  description = "The web app's custom domain on CloudFront, such as hidden-gems.example.dev."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.web_domain))
    error_message = "web_domain must be a lower-case host name, without scheme or path."
  }
}

variable "api_domain" {
  description = "The gateway's custom domain on CloudFront, such as api-hidden-gems.example.dev. Required: the function's PUBLIC_BASE_URL and the web build's VITE_API_BASE_URL are known before the apply only through it."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.api_domain))
    error_message = "api_domain must be a lower-case host name, without scheme or path."
  }
}

variable "storybook_domain" {
  description = "The Storybook's custom domain on CloudFront, such as storybook-hidden-gems.example.dev."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.storybook_domain))
    error_message = "storybook_domain must be a lower-case host name, without scheme or path."
  }
}

variable "dns_zone" {
  description = "The Cloudflare zone the three domains are in. Terraform keeps their CNAME records and their certificate's validation records there."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}$", var.dns_zone))
    error_message = "dns_zone must be a lower-case domain such as example.com."
  }
  validation {
    condition = alltrue([
      for d in [var.web_domain, var.api_domain, var.storybook_domain] : endswith(d, ".${var.dns_zone}")
    ])
    error_message = "web_domain, api_domain and storybook_domain must be inside dns_zone."
  }
}

variable "lambda_memory_mb" {
  description = "The function's memory. Lambda gives CPU in proportion (about one vCPU at 1769 MB); the data server's mongod and sharp need about 1 GB between them, and more CPU makes a cold start's seed faster."
  type        = number
  default     = 2048

  validation {
    condition     = var.lambda_memory_mb >= 1024 && var.lambda_memory_mb <= 10240
    error_message = "lambda_memory_mb must be between 1024 and 10240."
  }
}

variable "lambda_reserved_concurrency" {
  description = "Most execution environments at once, which bounds cost. -1: no reservation (the account's unreserved pool). A new account's limit is 10, and Lambda refuses a reservation that leaves fewer than 10 unreserved, so set this only after raising that limit."
  type        = number
  default     = -1

  validation {
    condition     = var.lambda_reserved_concurrency == -1 || (var.lambda_reserved_concurrency >= 1 && var.lambda_reserved_concurrency <= 20)
    error_message = "lambda_reserved_concurrency must be -1 or between 1 and 20."
  }
}

variable "log_retention_days" {
  description = "How long CloudWatch keeps the function's logs."
  type        = number
  default     = 14
}

# --- The deploy role's session (providers.tf). Ephemeral: never in the plan
# file or the state.

variable "aws_access_key_id" {
  description = "The deploy role session's access key ID. Null: the AWS provider's default credential chain."
  type        = string
  default     = null
  ephemeral   = true
  sensitive   = true
}

variable "aws_secret_access_key" {
  description = "The deploy role session's secret access key."
  type        = string
  default     = null
  ephemeral   = true
  sensitive   = true
}

variable "aws_session_token" {
  description = "The deploy role session's token."
  type        = string
  default     = null
  ephemeral   = true
  sensitive   = true
}

variable "api_throttle_rate" {
  description = "Requests a second the HTTP API passes to the function. CloudFront answers cached requests itself, so this mostly bounds callers that bypass it."
  type        = number
  default     = 50
}

variable "api_throttle_burst" {
  description = "Burst of requests the HTTP API allows above api_throttle_rate."
  type        = number
  default     = 100
}
