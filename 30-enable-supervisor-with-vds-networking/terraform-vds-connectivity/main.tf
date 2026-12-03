#---------------+------------------------------------------------------------------------------+
# Script Name   | main.tf                                                                      |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.1                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Configure VLAN port groups on an existing distributed switch.                |
#---------------+------------------------------------------------------------------------------+

#---------------+------------------------------------------------------------------------------+
# Requirement   | Details                                                                      |
# Runtime       | Terraform >= 1.11, < 2.0; macOS, Linux or Windows.                           |
# Provider      | vmware/vsphere 2.17.2; native provider resources only.                       |
# Access        | vCenter HTTPS 443; System.View and System.Read.                              |
# Privileges    | DVPortgroup.Create, DVPortgroup.Modify and DVPortgroup.Delete.               |
# Inputs        | terraform.tfvars; write access for providers, plans and state.               |
# Prerequisites | Existing datacenter and VDS; required VLANs on physical uplinks.             |
# Lifecycle     | Apply creates or updates managed groups; destroy deletes them.               |
# Scope         | Existing VDS, host networking and physical switches are retained.            |
#---------------+------------------------------------------------------------------------------+

# Resolve the datacenter containing the distributed switch.
data "vsphere_datacenter" "management" {
  name = var.datacenter_name
}

# Resolve the existing distributed switch within the selected datacenter.
data "vsphere_distributed_virtual_switch" "management" {
  name          = var.vds_name
  datacenter_id = data.vsphere_datacenter.management.id
}

# Create the configured VLAN port groups with static binding and automatic expansion.
resource "vsphere_distributed_port_group" "port_groups" {
  for_each = {
    (var.flb_management_portgroup_name) = var.flb_management_vlan_id
    (var.flb_workload_portgroup_name)   = var.flb_workload_vlan_id
    (var.flb_frontend_portgroup_name)   = var.flb_frontend_vlan_id
  }

  name                            = each.key
  distributed_virtual_switch_uuid = data.vsphere_distributed_virtual_switch.management.id
  type                            = "earlyBinding"
  number_of_ports                 = var.initial_ports
  auto_expand                     = true
  vlan_id                         = each.value

}
