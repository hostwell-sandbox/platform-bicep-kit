// vm-linux.bicep
// Managed VM tier building block: VNet + NSG + static public IP with DNS name + NIC + Ubuntu VM,
// system-assigned identity, boot diagnostics, platform patching, optional Azure Monitor Agent
// with a data collection rule sending syslog + basic performance counters to Log Analytics.
// No inbound SSH by default: day-to-day operations use "Run Command" through Azure RBAC.

@description('Base name, e.g. cust-tst-kuma-prod')
param name string

param location string = resourceGroup().location

@description('VM size. Standard_B1s is in the free account (750 h/month for 12 months).')
param vmSize string = 'Standard_B1s'

param adminUsername string = 'azureops'

@description('SSH public key (ssh-ed25519 or ssh-rsa ...). Required by Linux even if SSH is closed.')
param sshPublicKey string

@description('DNS label: <label>.<region>.cloudapp.azure.com')
param dnsLabel string

@description('cloud-init (or script) passed to the VM on first boot, base64 encoded. Empty = none.')
param customDataBase64 string = ''

@description('OS disk type. Premium_LRS at 64 GB = P6, included in the free account for 12 months.')
@allowed([
  'Premium_LRS'
  'StandardSSD_LRS'
  'Standard_LRS'
])
param osDiskType string = 'Premium_LRS'

@minValue(30)
param osDiskSizeGB int = 64

@description('OS disk name. After a Replace existing restore, set this to the restored disk name.')
param osDiskName string = 'osdisk-${name}'

@description('Inbound TCP ports open to the internet (e.g. 80/443 for a web front end).')
param publicPorts array = [
  80
  443
]

@description('Allow SSH (22) from this CIDR only. Empty = SSH closed (recommended).')
param sshSourceCidr string = ''

@description('AutomaticByPlatform = Azure Update Manager patches on a safe schedule. ImageDefault = Ubuntu unattended-upgrades only.')
@allowed([
  'AutomaticByPlatform'
  'ImageDefault'
])
param patchMode string = 'AutomaticByPlatform'

@description('Workspace for Azure Monitor Agent data. Empty = no agent.')
param workspaceId string = ''

param tags object = {}

var vnetName = 'vnet-${name}'
var subnetName = 'snet-vm'

var portRules = [for (p, i) in publicPorts: {
  name: 'Allow-Inbound-${p}'
  properties: {
    priority: 200 + i
    direction: 'Inbound'
    access: 'Allow'
    protocol: 'Tcp'
    sourceAddressPrefix: 'Internet'
    sourcePortRange: '*'
    destinationAddressPrefix: '*'
    destinationPortRange: string(p)
  }
}]

var sshRule = empty(sshSourceCidr)
  ? []
  : [
      {
        name: 'Allow-SSH-Admin'
        properties: {
          priority: 300
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: sshSourceCidr
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '22'
        }
      }
    ]

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-${name}'
  location: location
  tags: tags
  properties: {
    securityRules: concat(portRules, sshRule)
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.20.0.0/24'
      ]
    }
    subnets: [
      {
        name: subnetName
        properties: {
          addressPrefix: '10.20.0.0/26'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

resource pip 'Microsoft.Network/publicIPAddresses@2024-05-01' = {
  name: 'pip-${name}'
  location: location
  tags: tags
  sku: {
    name: 'Standard'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
    dnsSettings: {
      domainNameLabel: dnsLabel
    }
  }
}

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${name}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: '${vnet.id}/subnets/${subnetName}'
          }
          publicIPAddress: {
            id: pip.id
          }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: 'vm-${name}'
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    storageProfile: {
      imageReference: {
        publisher: 'Canonical'
        offer: 'ubuntu-24_04-lts'
        sku: 'server'
        version: 'latest'
      }
      osDisk: {
        name: osDiskName
        createOption: 'FromImage'
        diskSizeGB: osDiskSizeGB
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: osDiskType
        }
      }
    }
    osProfile: {
      computerName: take(replace('vm-${name}', '_', '-'), 63)
      adminUsername: adminUsername
      customData: empty(customDataBase64) ? null : customDataBase64
      linuxConfiguration: {
        disablePasswordAuthentication: true
        provisionVMAgent: true
        ssh: {
          publicKeys: [
            {
              path: '/home/${adminUsername}/.ssh/authorized_keys'
              keyData: sshPublicKey
            }
          ]
        }
        patchSettings: {
          patchMode: patchMode
          assessmentMode: patchMode == 'AutomaticByPlatform' ? 'AutomaticByPlatform' : 'ImageDefault'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true // managed storage account, no extra resource needed
      }
    }
  }
}

resource ama 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = if (!empty(workspaceId)) {
  parent: vm
  name: 'AzureMonitorLinuxAgent'
  location: location
  properties: {
    publisher: 'Microsoft.Azure.Monitor'
    type: 'AzureMonitorLinuxAgent'
    typeHandlerVersion: '1.21'
    autoUpgradeMinorVersion: true
    enableAutomaticUpgrade: true
  }
}

resource dcr 'Microsoft.Insights/dataCollectionRules@2023-03-11' = if (!empty(workspaceId)) {
  name: 'dcr-${name}'
  location: location
  tags: tags
  kind: 'Linux'
  properties: {
    dataSources: {
      syslog: [
        {
          name: 'syslog'
          streams: [
            'Microsoft-Syslog'
          ]
          facilityNames: [
            'auth'
            'authpriv'
            'daemon'
            'kern'
            'syslog'
            'user'
          ]
          logLevels: [
            'Warning'
            'Error'
            'Critical'
            'Alert'
            'Emergency'
          ]
        }
      ]
      performanceCounters: [
        {
          name: 'perf'
          streams: [
            'Microsoft-Perf'
          ]
          samplingFrequencyInSeconds: 60
          counterSpecifiers: [
            'Processor(*)\\% Processor Time'
            'Memory(*)\\% Used Memory'
            'Logical Disk(*)\\% Used Space'
          ]
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'la'
          workspaceResourceId: workspaceId
        }
      ]
    }
    dataFlows: [
      {
        streams: [
          'Microsoft-Syslog'
          'Microsoft-Perf'
        ]
        destinations: [
          'la'
        ]
      }
    ]
  }
}

resource dcrAssoc 'Microsoft.Insights/dataCollectionRuleAssociations@2023-03-11' = if (!empty(workspaceId)) {
  name: 'dcra-${name}'
  scope: vm
  properties: {
    dataCollectionRuleId: dcr.id
  }
}

output vmId string = vm.id
output vmName string = vm.name
output fqdn string = pip.properties.dnsSettings.fqdn
output publicIp string = pip.properties.ipAddress
output principalId string = vm.identity.principalId
