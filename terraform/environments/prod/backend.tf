terraform {
  backend "s3" {
    bucket       = "releaseguard-tfstate-398915901504"
    key          = "prod/terraform.tfstate"
    region       = "ap-south-1"
    encrypt      = true
    use_lockfile = true
  }
}