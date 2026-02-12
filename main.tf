terraform {
  required_providers {
    azurerm = {
        source = "hashicorp/azurerm"
        version = "~> 3.0"
    }
  }
}

# Remote state backend: stores .tfstate in Azure Blob Storage
# Prevents state from living only on my laptop (production safety)
terraform {
  backend "azurerm" {
    resource_group_name = "tfstate-rg"
    storage_account_name = "drst1040"
    container_name = "tfstate"
    key = "landing-zone-phase2.tfstate"
  }
}

# AzureRM provider configuration
# Required even with empty features block (AzureRM v3+ requirement)
provider "azurerm" {
    features {}  
}

# Resource group: top-level container for all Azure resources
# Tagged with environment for cost tracking & filtering
resource "azurerm_resource_group" "main" {
    name = "rg-${var.environment}"
    location = var.location
    tags = {
        environment = var.environment
    }  
}

resource "azurerm_virtual_network" "main" {
    name = "vnet-${var.environment}"
    address_space = ["10.0.0.0/16"]
    location = var.location
    resource_group_name = azurerm_resource_group.main.name  
}

# Web subnet: front-tier workloads (public-facing)
resource "azurerm_subnet" "web" {
    name = "web-subnet"
    resource_group_name = azurerm_resource_group.main.name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes = ["10.0.1.0/24"]

    depends_on = [azurerm_virtual_network.main]
}

 #App subnet: middle-tier logic (application servers)
resource "azurerm_subnet" "app" {
    name = "app-subnet"
    resource_group_name = azurerm_resource_group.main.name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes = ["10.0.2.0/24"]

    depends_on = [azurerm_virtual_network.main]
}

# Data subnet: back-tier storage (databases, caches)
resource "azurerm_subnet" "data" {
    name = "data-subnet"
    resource_group_name = azurerm_resource_group.main.name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes = ["10.0.3.0/24"]

    depends_on = [azurerm_virtual_network.main]
}

# Network Security Group (NSG): firewall rules for subnet-level access control
# Only allows SSH (port 22) from internet

resource "azurerm_network_security_group" "web" {
    name = "nsg-web-${var.environment}"
    location = var.location
    resource_group_name = azurerm_resource_group.main.name

    security_rule {
        name = "AllowSSH"
        priority = 100
        direction = "Inbound"
        access = "Allow"
        protocol = "Tcp"
        source_port_range = "*"
        destination_port_range = "22"
        source_address_prefix = "*"
        destination_address_prefix = "*"
    }
}

# Read SSH public key from disk (using this for VM authentication)
locals {
  ssh_public_key = file("C:/Users/DevRex/.ssh/id_rsa_terraform.pub")
}

# Public IP: internet-facing address for SSH access to the VM
# Standard SKU required for free trials (Basic SKU blocked on new subs)
resource "azurerm_public_ip" "vm" {
    name = "pip-vm-${var.environment}"
    location = var.location
    resource_group_name = azurerm_resource_group.main.name
    allocation_method = "Static"
    sku = "Standard" 
}

# Network Interface (NIC): connects VM to subnet + attaches public IP
# Also applies NSG directly to NIC
resource "azurerm_network_interface" "vm" {
    name = "nic-vm-${var.environment}"
    location = var.location
    resource_group_name = azurerm_resource_group.main.name

    ip_configuration {
        name = "internal"
        subnet_id = azurerm_subnet.web.id
        private_ip_address_allocation = "Dynamic"
        public_ip_address_id = azurerm_public_ip.vm.id 
    }  
}

# Associate NSG with NIC (required pattern in AzureRM v3+)
# Separates security policy from network config for cleaner IaC
resource "azurerm_network_interface_security_group_association" "vm" {
    network_interface_id = azurerm_network_interface.vm.id
    network_security_group_id = azurerm_network_security_group.web.id
}

# Linux VM: validation instance in web subnet
# Uses SSH key auth (no passwords)
resource "azurerm_linux_virtual_machine" "vm" {
    name = "vm-${var.environment}"
    location = var.location
    resource_group_name = azurerm_resource_group.main.name 
    network_interface_ids = [azurerm_network_interface.vm.id]
    size = "standard_D2_v3" 
    
    #Security: disable password auth entirely (SSH keys only)
    disable_password_authentication = true

    os_disk {
      caching = "ReadWrite"
      storage_account_type = "Standard_LRS"
    }

    # Ubuntu 22.04 LTS (jammy) — current stable LTS release
    source_image_reference {
        publisher = "Canonical"
        offer = "0001-com-ubuntu-server-jammy"
        sku =  "22_04-lts"
        version = "latest"
    }

    admin_username = "azureuser"

    # SSH key auth: embed public key into VM's authorized_keys
    admin_ssh_key {
      username = "azureuser"
      public_key = local.ssh_public_key
    }
}

