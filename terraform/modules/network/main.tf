################################################################################
# VNet + subnets sized for AKS Azure CNI (separate node + pod subnets), AGW,
# and a /24 for private endpoints. Each subnet has an NSG with a deny-by-default
# baseline and explicit allows for the traffic that subnet legitimately serves.
################################################################################

resource "azurerm_virtual_network" "main" {
  name                = "vnet-${var.name_prefix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = [var.vnet_address_space]
  tags                = var.tags
}

locals {
  subnets = {
    "agw" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 8, 1)   # 10.50.1.0/24
      delegations    = []
      service_endpoints = ["Microsoft.KeyVault"]
    }
    "aks-nodes" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 6, 2)   # 10.50.8.0/22
      delegations    = []
      service_endpoints = ["Microsoft.KeyVault", "Microsoft.Storage"]
    }
    "aks-pods" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 6, 4)   # 10.50.16.0/22
      delegations    = ["Microsoft.ContainerService/managedClusters"]
      service_endpoints = []
    }
    "aks-api" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 8, 3)   # 10.50.3.0/24
      delegations    = []
      service_endpoints = []
    }
    "pe" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 8, 4)   # 10.50.4.0/24
      delegations    = []
      service_endpoints = []
    }
    "jumpbox" = {
      address_prefix = cidrsubnet(var.vnet_address_space, 8, 5)   # 10.50.5.0/24
      delegations    = []
      service_endpoints = []
    }
  }
}

resource "azurerm_subnet" "main" {
  for_each = local.subnets

  name                 = "snet-${each.key}"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = [each.value.address_prefix]
  service_endpoints    = each.value.service_endpoints

  # private_endpoint_network_policies must be Enabled to apply NSGs to the PE subnet
  private_endpoint_network_policies = each.key == "pe" ? "Enabled" : "Enabled"

  dynamic "delegation" {
    for_each = each.value.delegations
    content {
      name = "delegation-${each.key}"
      service_delegation {
        name    = delegation.value
        actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
      }
    }
  }
}

################################################################################
# NSGs — deny-by-default with explicit allows.
################################################################################

resource "azurerm_network_security_group" "agw" {
  name                = "nsg-${var.name_prefix}-agw"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  # AGW v2 control plane (mandatory)
  security_rule {
    name                       = "Allow-AGW-Mgmt"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "65200-65535"
    source_address_prefix      = "GatewayManager"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Allow-Internet-HTTPS"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Allow-AzureLB"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "AzureLoadBalancer"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Deny-All-Other-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_security_group" "aks_nodes" {
  name                = "nsg-${var.name_prefix}-aks-nodes"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "Allow-VNet-Inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "VirtualNetwork"
  }

  security_rule {
    name                       = "Deny-Internet-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_security_group" "pe" {
  name                = "nsg-${var.name_prefix}-pe"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "Allow-VNet-PrivateEndpoint"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Deny-All-Other-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

################################################################################
# NSG associations
################################################################################

resource "azurerm_subnet_network_security_group_association" "agw" {
  subnet_id                 = azurerm_subnet.main["agw"].id
  network_security_group_id = azurerm_network_security_group.agw.id
}

resource "azurerm_subnet_network_security_group_association" "aks_nodes" {
  subnet_id                 = azurerm_subnet.main["aks-nodes"].id
  network_security_group_id = azurerm_network_security_group.aks_nodes.id
}

resource "azurerm_subnet_network_security_group_association" "pe" {
  subnet_id                 = azurerm_subnet.main["pe"].id
  network_security_group_id = azurerm_network_security_group.pe.id
}

################################################################################
# Route table for AKS nodes — 0.0.0.0/0 via firewall (placeholder for hub).
# Comment out the default route in dev where you don't have an Azure Firewall.
################################################################################

resource "azurerm_route_table" "aks" {
  name                = "rt-${var.name_prefix}-aks"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_subnet_route_table_association" "aks" {
  subnet_id      = azurerm_subnet.main["aks-nodes"].id
  route_table_id = azurerm_route_table.aks.id
}
