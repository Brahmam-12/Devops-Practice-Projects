terraform {
  required_version = ">1.4"
  required_providers {
    azurerm = {
        version = ">=4.0"
        source = "hashicorp/azurerm"
    }
  }
}

provider "azurerm" {
  features {
    
  }
}

module "resoure_group" {
  source = "./modules/resource-group"
  name = var.rsg_name
  location = var.location
}

module "container_registry" {
    source = "./modules/acr"
    acr_name = var.acr
    location = var.location
    rsg = module.resoure_group.name
    admin_enabled = var.admin_enabled
}

module "aks_cluster" {
  source = "./modules/aks"
  name = var.aks
  location = var.location
  rsg = module.resoure_group.name
  node_count = var.node_count
  node_name = var.node_name
  vm_size = var.vm_size_name
  dns_prefix = var.dns_prefix
  acr_id = module.container_registry.id
}

# module "webapp" {
#   source = "./modules/webapp"
#   location = var.location
#   rsg = module.resoure_group.name
#   service_plan_name = var.service_plan_name
#   web_app_name = var.web_app_name
#   sku = var.sku
#   os_type = var.os_type
# }