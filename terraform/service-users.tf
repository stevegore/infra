# One IAM user per S3-compatible client, each limited to its own bucket.
#
# Until 2026-12-26 Caddy and CNPG used Customer Secret Keys minted on Steve's own
# administrator user, so either key could read or delete every bucket in the
# tenancy, vault-storage included.
#
# The secret keys are minted out-of-band (Terraform would keep them in state):
#   scripts/provision-s3-user-key.sh caddy-acme | pg-backups
locals {
  s3_service_users = {
    caddy-acme = "Caddy ACME state via certmagic-s3"
    pg-backups = "CNPG base backups and WAL for pg-shared"
  }
}

resource "oci_identity_user" "s3" {
  for_each       = local.s3_service_users
  compartment_id = var.tenancy_ocid
  name           = "svc-${each.key}"
  description    = each.value
}

# Nothing but S3-compatible keys: no console password, API key or auth token.
resource "oci_identity_user_capabilities_management" "s3" {
  for_each                     = local.s3_service_users
  user_id                      = oci_identity_user.s3[each.key].id
  can_use_customer_secret_keys = true
  can_use_api_keys             = false
  can_use_auth_tokens          = false
  can_use_console_password     = false
  can_use_smtp_credentials     = false
}

resource "oci_identity_group" "s3" {
  for_each       = local.s3_service_users
  compartment_id = var.tenancy_ocid
  name           = "svc-${each.key}"
  description    = each.value
}

resource "oci_identity_user_group_membership" "s3" {
  for_each = local.s3_service_users
  user_id  = oci_identity_user.s3[each.key].id
  group_id = oci_identity_group.s3[each.key].id
}

resource "oci_identity_policy" "s3" {
  for_each       = local.s3_service_users
  compartment_id = oci_identity_compartment.export_main.id
  name           = "svc-${each.key}"
  description    = "${each.value}: its own bucket only"
  statements = [
    "Allow group ${oci_identity_group.s3[each.key].name} to read buckets in compartment main where target.bucket.name='${each.key}'",
    "Allow group ${oci_identity_group.s3[each.key].name} to manage objects in compartment main where target.bucket.name='${each.key}'",
  ]
}
