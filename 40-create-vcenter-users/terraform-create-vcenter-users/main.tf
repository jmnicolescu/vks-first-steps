#---------------+------------------------------------------------------------------------------------+
# Script Name   | main.tf                                                                            |
# Updated       | 2026-11-30                                                                         |
# Version       | 1.7                                                                                |
# VCF Version   | 9.1.1                                                                              |
# Description   | Manage SSO users and memberships with vSphere and permissions through REST.        |
#---------------+------------------------------------------------------------------------------------+

#---------------+------------------------------------------------------------------------------------+
# Requirement   | Details                                                                            |
#---------------+------------------------------------------------------------------------------------+
# Runtime       | Terraform >= 1.10.0 on macOS, Linux or Windows.                                    |
# Providers     | vmware/vsphere 2.17.1; magodo/restful 0.25.2.                                      |
# Inputs        | terraform.tfvars and companion .tf files in this directory.                        |
# Access        | HTTPS access to vCenter 9.1.1 with SSO administrator credentials.                  |
# Targets       | Existing Supervisor folder, roles and built-in SSO groups.                         |
# Local files   | Write access for Terraform data and state; protect credentials and state.          |
# Ownership     | Discover existing lab accounts, groups and permissions for import.                 |
# Membership    | Merge existing group membership with the configured lab accounts.                  |
#---------------+------------------------------------------------------------------------------------+

locals {
  vi_json_path    = "/sdk/vim25/9.1.1.0"
  permission_path = "/api/vcenter/authorization/permissions"
  lab_group_names = {
    users          = var.lab_user_group
    administrators = var.lab_admin_group
  }
}

# Resolve the UserDirectory reference from vCenter service content.
data "restful_resource" "service_content" {
  provider = restful.session
  id       = "${local.vi_json_path}/ServiceInstance/ServiceInstance/content"
}

# Find existing local SSO accounts in the configured SSO domain.
data "restful_resource" "lab_user_lookup" {
  for_each = var.lab_namespace_users
  id       = "${local.vi_json_path}/UserDirectory/${data.restful_resource.service_content.output.userDirectory.value}/RetrieveUserGroups"
  method   = "POST"
  body = {
    domain     = var.sso_domain
    searchStr  = each.key
    exactMatch = false
    findUsers  = true
    findGroups = false
  }
}

# Find the two lab groups if they have already been created.
data "restful_resource" "lab_group_lookup" {
  for_each = local.lab_group_names
  id       = "${local.vi_json_path}/UserDirectory/${data.restful_resource.service_content.output.userDirectory.value}/RetrieveUserGroups"
  method   = "POST"
  body = {
    domain     = var.sso_domain
    searchStr  = each.value
    exactMatch = false
    findUsers  = false
    findGroups = true
  }
}

locals {
  # Domain searches return unqualified names and can include substring matches.
  existing_lab_users = merge({}, [
    for username, result in data.restful_resource.lab_user_lookup : {
      for entry in result.output : username => entry.principal
      if lower(entry.principal) == lower(username)
    }
  ]...)
  existing_lab_groups = merge({}, [
    for group, result in data.restful_resource.lab_group_lookup : {
      for entry in result.output : group => entry.principal
      if lower(entry.principal) == lower(local.lab_group_names[group])
    }
  ]...)
}

# Read existing lab groups so their descriptions, users and nested groups are retained.
data "vsphere_sso_group" "lab" {
  for_each = local.existing_lab_groups
  name     = each.value
  domain   = var.sso_domain
}

# Adopt existing SSO accounts at their username-keyed resource addresses.
import {
  for_each = local.existing_lab_users
  to       = vsphere_sso_user.lab_namespace_users[each.key]
  id       = "${each.value}@${var.sso_domain}"
}

# Adopt LabUsers when it already exists.
import {
  for_each = { for key, name in local.existing_lab_groups : key => name if key == "users" }
  to       = vsphere_sso_group.lab_users
  id       = "${each.value}@${var.sso_domain}"
}

# Adopt LabAdministrators when it already exists.
import {
  for_each = { for key, name in local.existing_lab_groups : key => name if key == "administrators" }
  to       = vsphere_sso_group.lab_administrators
  id       = "${each.value}@${var.sso_domain}"
}

# Move the original labuser account to its username-keyed address.
moved {
  from = vsphere_sso_user.lab_user
  to   = vsphere_sso_user.lab_namespace_users["labuser"]
}

# Move the original labadministrator account to its username-keyed address.
moved {
  from = vsphere_sso_user.lab_admin
  to   = vsphere_sso_user.lab_namespace_users["labadministrator"]
}

# Create all configured SSO accounts with the shared initial password.
resource "vsphere_sso_user" "lab_namespace_users" {
  for_each = var.lab_namespace_users
  name     = lookup(local.existing_lab_users, each.key, each.key)
  domain   = var.sso_domain
  password = var.vcenter_password

  lifecycle {
    ignore_changes = [password, first_name, last_name, email_address, description]
  }
}

# Add the configured regular accounts and preserve existing LabUsers membership.
resource "vsphere_sso_group" "lab_users" {
  name        = lookup(local.existing_lab_groups, "users", var.lab_user_group)
  description = try(data.vsphere_sso_group.lab["users"].description, null)

  dynamic "member_user" {
    for_each = setunion(
      toset(try(data.vsphere_sso_group.lab["users"].member_user, [])),
      toset([
        for username, user in vsphere_sso_user.lab_namespace_users :
        { name = user.name, domain = user.domain }
        if username != var.lab_admin
      ])
    )
    content {
      name   = member_user.value.name
      domain = member_user.value.domain
    }
  }

  dynamic "member_group" {
    for_each = try(data.vsphere_sso_group.lab["users"].member_group, [])
    content {
      name   = member_group.value.name
      domain = member_group.value.domain
    }
  }
}

# Add the lab administrator and preserve existing LabAdministrators membership.
resource "vsphere_sso_group" "lab_administrators" {
  name        = lookup(local.existing_lab_groups, "administrators", var.lab_admin_group)
  description = try(data.vsphere_sso_group.lab["administrators"].description, null)

  dynamic "member_user" {
    for_each = setunion(
      toset(try(data.vsphere_sso_group.lab["administrators"].member_user, [])),
      toset([{
        name   = vsphere_sso_user.lab_namespace_users[var.lab_admin].name
        domain = vsphere_sso_user.lab_namespace_users[var.lab_admin].domain
      }])
    )
    content {
      name   = member_user.value.name
      domain = member_user.value.domain
    }
  }

  dynamic "member_group" {
    for_each = try(data.vsphere_sso_group.lab["administrators"].member_group, [])
    content {
      name   = member_group.value.name
      domain = member_group.value.domain
    }
  }
}

# Read the existing shared groups before adding the lab administrator.
# Retain every discovered user, nested group and description.
# Avoid concurrent membership edits between plan and apply.
locals {
  shared_groups = {
    administrators = var.sso_admin_group
    providers      = var.sso_provider_group
  }
}

data "vsphere_sso_group" "shared" {
  for_each = local.shared_groups
  name     = each.value
  domain   = var.sso_domain
}

# Adopt existing shared groups; never attempt to create replacement built-in groups.
import {
  for_each = local.shared_groups
  to       = vsphere_sso_group.shared[each.key]
  id       = "${each.value}@${var.sso_domain}"
}

resource "vsphere_sso_group" "shared" {
  for_each    = local.shared_groups
  name        = each.value
  description = data.vsphere_sso_group.shared[each.key].description

  dynamic "member_user" {
    for_each = setunion(
      toset(data.vsphere_sso_group.shared[each.key].member_user),
      toset([{
        name   = vsphere_sso_user.lab_namespace_users[var.lab_admin].name
        domain = vsphere_sso_user.lab_namespace_users[var.lab_admin].domain
      }])
    )
    content {
      name   = member_user.value.name
      domain = member_user.value.domain
    }
  }

  dynamic "member_group" {
    for_each = data.vsphere_sso_group.shared[each.key].member_group
    content {
      name   = member_group.value.name
      domain = member_group.value.domain
    }
  }

  # This blocks terraform destroy while the built-in groups remain in state.
  # These additive memberships must be revoked explicitly when changing users.
  lifecycle {
    prevent_destroy = true
  }

  depends_on = [restful_resource.root_permission]
}

data "vsphere_folder" "supervisor" {
  path = var.supervisor_folder
}

data "vsphere_folder" "root" {
  path = "/"
}

# Resolve the exact role labels returned by the vSphere API.
data "vsphere_role" "supervisor" {
  label = var.supervisor_role
}

data "vsphere_role" "administrator" {
  label = var.lab_admin_role
}

# Find direct permissions and use the API's canonical principal for existing entries.
data "restful_resource" "lab_permission_lookup" {
  for_each = {
    supervisor = data.vsphere_folder.supervisor.id
    root       = data.vsphere_folder.root.id
  }
  id     = local.permission_path
  method = "POST"
  query  = { action = ["list"] }
  body = {
    filter = {
      objects = [{ type = "Folder", id = each.value }]
      principals = [{
        type   = "GROUP"
        name   = lookup(local.existing_lab_groups, "administrators", var.lab_admin_group)
        domain = var.sso_domain
      }]
    }
  }
}

locals {
  existing_permissions = {
    for scope, result in data.restful_resource.lab_permission_lookup :
    scope => one(result.output.items)
    if length(result.output.items) > 0
  }

  existing_permission_import_ids = {
    for scope, permission in local.existing_permissions :
    scope => jsonencode({
      id   = "${local.permission_path}/${permission.permission}"
      path = local.permission_path
      body = {
        object      = null
        principal   = null
        role        = null
        propagating = null
      }
    })
  }
}

# Adopt the existing direct permission on the Supervisor folder.
import {
  for_each = { for scope, id in local.existing_permission_import_ids : scope => id if scope == "supervisor" }
  to       = restful_resource.supervisor_permission
  id       = each.value
}

# Adopt the existing direct permission on the vCenter inventory root.
import {
  for_each = { for scope, id in local.existing_permission_import_ids : scope => id if scope == "root" }
  to       = restful_resource.root_permission
  id       = each.value
}

# Assign the propagated Supervisor Administrator permission.
resource "restful_resource" "supervisor_permission" {
  path            = local.permission_path
  read_path       = "$(path)/$(body)"
  create_method   = "POST"
  update_method   = "PATCH"
  delete_method   = "DELETE"
  force_new_attrs = ["object", "principal"]

  body = {
    object = {
      type = "Folder"
      id   = data.vsphere_folder.supervisor.id
    }
    principal = try(local.existing_permissions["supervisor"].info.principal, {
      type   = "GROUP"
      name   = vsphere_sso_group.lab_administrators.name
      domain = upper(var.sso_domain)
    })
    role        = data.vsphere_role.supervisor.id
    propagating = true
  }

  # PATCH uses is_propagating; POST and GET use propagating.
  merge_patch_disabled = true
  update_body_patches = [{
    path = ""
    raw_json = jsonencode({
      role           = data.vsphere_role.supervisor.id
      is_propagating = true
    })
  }]
}

# Assign the propagated root Administrator permission after the Supervisor grant.
resource "restful_resource" "root_permission" {
  path            = local.permission_path
  read_path       = "$(path)/$(body)"
  create_method   = "POST"
  update_method   = "PATCH"
  delete_method   = "DELETE"
  force_new_attrs = ["object", "principal"]

  body = {
    object = {
      type = "Folder"
      id   = data.vsphere_folder.root.id
    }
    principal = try(local.existing_permissions["root"].info.principal, {
      type   = "GROUP"
      name   = vsphere_sso_group.lab_administrators.name
      domain = upper(var.sso_domain)
    })
    role        = data.vsphere_role.administrator.id
    propagating = true
  }

  merge_patch_disabled = true
  update_body_patches = [{
    path = ""
    raw_json = jsonencode({
      role           = data.vsphere_role.administrator.id
      is_propagating = true
    })
  }]

  # Create Supervisor access before inherited root Administrator access.
  depends_on = [restful_resource.supervisor_permission]
}
