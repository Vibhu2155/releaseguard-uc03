# Version contract for the ReleaseGuard UC03 pipeline module.
#
# Constraints mirror Member 1's root configuration (terraform/environments/prod):
#   required_version = ">= 1.10.0"
#   aws provider     = "= 6.75.0"
#
# A reusable module must not pin an exact provider version, so the constraint
# here is the compatible range "~> 6.75" (>= 6.75.0, < 7.0.0). Member 1's pinned
# 6.75.0 satisfies it, and the root module still has the final say.
#
# No provider block, no backend block and no credentials live in this module:
# the caller supplies the provider (region, default_tags, authentication).
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
