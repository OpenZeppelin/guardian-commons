account_id      = "111122223333"
region          = "us-east-1"
name            = "guardian-example"
stage           = "dev"
throwaway       = true
certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/00000000-0000-0000-0000-000000000000"
ca_bundle_file  = "envs/example/rds-ca.pem"
# image is passed by CI: -var image=ghcr.io/openzeppelin/<product>@sha256:<digest>
