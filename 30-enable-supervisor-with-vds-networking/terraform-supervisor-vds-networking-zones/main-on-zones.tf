#---------------+------------------------------------------------------------------------------+
# Script Name   | main-on-zones.tf                                                             |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.2                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Create a zone and enable its VDS Supervisor and load balancer.               |
#---------------+------------------------------------------------------------------------------+

#---------------+------------------------------------------------------------------------------+
# Requirement   | Details                                                                      |
#---------------+------------------------------------------------------------------------------+
# Runtime       | Terraform >= 1.11, < 2.0; macOS, Linux or Windows.                           |
# Provider      | vmware/vsphere 2.17.2; native resources and data sources.                    |
# Access        | vCenter HTTPS 443; System.Read, Namespaces.Manage,                           |
#               | Zone.Manage and Zone.ObjectAttachable permissions.                           |
# Inputs        | terraform.tfvars; local write access for providers and state.                |
# Prerequisites | Existing HA/DRS cluster, storage policy and VDS port groups.                 |
# Lifecycle     | Creates zone and Supervisor; destroy removes both.                           |
# Completion    | Native provider waits for Supervisor enablement.                             |
#---------------+------------------------------------------------------------------------------+

# Resolve the configured datacenter by name.
data "vsphere_datacenter" "management" {
  name = var.datacenter_name
}

# Resolve the cluster in the selected datacenter.
data "vsphere_compute_cluster" "management" {
  name          = var.cluster_name
  datacenter_id = data.vsphere_datacenter.management.id
}

# Resolve the management distributed port group.
data "vsphere_network" "management" {
  name          = var.management_network_name
  datacenter_id = data.vsphere_datacenter.management.id
  filter {
    network_type = "DistributedVirtualPortgroup"
  }
}

# Resolve the workload distributed port group.
data "vsphere_network" "workload" {
  name          = var.workload_network_name
  datacenter_id = data.vsphere_datacenter.management.id
  filter {
    network_type = "DistributedVirtualPortgroup"
  }
}

# Resolve the flb management distributed port group.
data "vsphere_network" "flb_management" {
  name          = var.flb_management_portgroup_name
  datacenter_id = data.vsphere_datacenter.management.id
  filter {
    network_type = "DistributedVirtualPortgroup"
  }
}

# Resolve the flb frontend distributed port group.
data "vsphere_network" "flb_frontend" {
  name          = var.flb_frontend_portgroup_name
  datacenter_id = data.vsphere_datacenter.management.id
  filter {
    network_type = "DistributedVirtualPortgroup"
  }
}

# Resolve the storage policy for Supervisor and load-balancer nodes.
data "vsphere_storage_policy" "supervisor" {
  name = var.storage_policy_name
}

# Create the Supervisor zone and associate the selected cluster.
resource "vsphere_zone" "supervisor" {
  name        = var.zone_name
  description = var.zone_description
  cluster_ids = [data.vsphere_compute_cluster.management.id]
}

# Enable the VDS Supervisor and Foundation Load Balancer on the managed zone.
resource "vsphere_supervisor_v2" "supervisor" {
  name  = var.supervisor_name
  zones = [vsphere_zone.supervisor.id]

  control_plane {
    # Provider 2.17.2 exposes size; the source script uses the API size_v2 field.
    size           = var.control_plane_size
    count          = var.control_plane_count
    storage_policy = data.vsphere_storage_policy.supervisor.id
    network {
      backing {
        segments = [data.vsphere_network.management.id]
      }
      services {
        dns {
          servers        = var.mgmt_dns_servers
          search_domains = var.search_domains
        }
        ntp {
          servers = var.mgmt_ntp_servers
        }
      }
      ip_management {
        dhcp_enabled    = false
        gateway_address = var.management_gateway
        ip_assignment {
          assignee = "NODE"
          range {
            address = var.management_first_ip
            count   = var.management_ip_count
          }
        }
      }
    }
  }

  workloads {
    network {
      vsphere {
        dvpg = data.vsphere_network.workload.id
      }
      services {
        dns {
          servers        = var.wkld_dns_servers
          search_domains = var.search_domains
        }
        ntp {
          servers = var.wkld_ntp_servers
        }
      }
      ip_management {
        dhcp_enabled    = false
        gateway_address = var.workload_gateway
        ip_assignment {
          assignee = "NODE"
          range {
            address = var.workload_first_ip
            count   = var.workload_ip_count
          }
        }
        ip_assignment {
          assignee = "SERVICE"
          range {
            address = cidrhost(var.service_cidr, 0)
            count   = pow(2, 32 - tonumber(split("/", var.service_cidr)[1]))
          }
        }
      }
    }
    edge {
      id = var.flb_name
      lb_address_range {
        address = var.flb_vip_first_ip
        count   = var.flb_vip_ip_count
      }
      foundation {
        deployment_target {
          zones           = [vsphere_zone.supervisor.id]
          storage_policy  = data.vsphere_storage_policy.supervisor.id
          deployment_size = var.flb_size
          availability    = var.flb_availability
        }
        interface {
          personas = ["MANAGEMENT"]
          network {
            network_type = "DVPG"
            dvpg_network {
              name    = var.flb_management_network_name
              network = data.vsphere_network.flb_management.id
              ipam    = "STATIC"
              ip_config {
                gateway = var.flb_management_gateway
                ip_range {
                  address = var.flb_management_first_ip
                  count   = var.flb_management_ip_count
                }
              }
            }
          }
        }
        interface {
          personas = ["FRONTEND"]
          network {
            network_type = "DVPG"
            dvpg_network {
              name    = var.flb_frontend_network_name
              network = data.vsphere_network.flb_frontend.id
              ipam    = "STATIC"
              ip_config {
                gateway = var.flb_frontend_gateway
                ip_range {
                  address = var.flb_frontend_first_ip
                  count   = var.flb_frontend_ip_count
                }
              }
            }
          }
        }
        interface {
          personas = ["WORKLOAD"]
          network {
            network_type = "PRIMARY_WORKLOAD"
          }
        }
        network_services {
          dns {
            servers        = var.flb_dns_servers
            search_domains = var.search_domains
          }
          ntp {
            servers = var.flb_ntp_servers
          }
        }
      }
    }
    kube_api_server_options {
      security {
        certificate_dns_names = var.api_dns_names
      }
    }
    storage {
      ephemeral_storage_policy = data.vsphere_storage_policy.supervisor.id
      image_storage_policy     = data.vsphere_storage_policy.supervisor.id
    }
  }
}

output "zone_id" {
  value = vsphere_zone.supervisor.id
}
