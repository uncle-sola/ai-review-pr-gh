resource "azurerm_network_security_group" "nsg" {
  name                = module.naming.convention["network_security_group"]
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
}

resource "azurerm_subnet_network_security_group_association" "subnet_nsg" {
  subnet_id                 = azurerm_subnet.subnet.id
  network_security_group_id = azurerm_network_security_group.nsg.id
}

# The NSG rules, one per line. To add a rule, add a line: the key is the rule's name in Azure.
locals {
  nsg_inbound = {
    Allow-SSH  = { priority = 101, from = "192.168.128.0/24", port = "22" }
    Allow-HTTP = { priority = 200, from = "192.168.128.0/24", port = "80" }
    Allow-RDP7 = { priority = 300, from = "192.168.120.0/24", port = "3389" }
  }
}

resource "azurerm_network_security_rule" "inbound" {
  for_each = local.nsg_inbound

  name                        = each.key
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = each.value.port
  source_address_prefix       = each.value.from
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.rg.name
  network_security_group_name = azurerm_network_security_group.nsg.name
}
