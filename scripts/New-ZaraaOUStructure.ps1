[CmdletBinding(SupportsShouldProcess)]
param()

$domainDN = (Get-ADDomain).DistinguishedName

# Parents are listed before their children
$ouPaths = @(
    'Zaraa Health'
    'Zaraa Health/Admin'
    'Zaraa Health/Admin/Accounts'
    'Zaraa Health/Admin/Groups'
    'Zaraa Health/Users'
    'Zaraa Health/Users/Main Campus'
    'Zaraa Health/Users/Main Campus/Laboratory'
    'Zaraa Health/Users/Main Campus/Radiology'
    'Zaraa Health/Users/Main Campus/Pharmacy'
    'Zaraa Health/Users/Main Campus/Nursing'
    'Zaraa Health/Users/Main Campus/Biomedical Engineering'
    'Zaraa Health/Users/Main Campus/Information Technology'
    'Zaraa Health/Users/Main Campus/Human Resources'
    'Zaraa Health/Users/Riverside Clinic'
    'Zaraa Health/Users/Riverside Clinic/Nursing'
    'Zaraa Health/Users/Riverside Clinic/Pharmacy'
    'Zaraa Health/Users/Riverside Clinic/Front Desk'
    'Zaraa Health/Groups'
    'Zaraa Health/Groups/Role'
    'Zaraa Health/Groups/Domain Local'
    'Zaraa Health/Service Accounts'
    'Zaraa Health/Workstations'
    'Zaraa Health/Workstations/Main Campus'
    'Zaraa Health/Workstations/Riverside Clinic'
    'Zaraa Health/Servers'
    'Zaraa Health/Disabled'
    'Zaraa Health/Disabled/Users'
    'Zaraa Health/Disabled/Computers'
)

foreach ($path in $ouPaths) {
    $parts = $path -split '/'
    $name  = $parts[-1]

    # Build the parent DN from the path, e.g. OU=Users,OU=Zaraa Health,DC=zaraainc,DC=local
    $parentDN = $domainDN
    if ($parts.Count -gt 1) {
        foreach ($part in $parts[0..($parts.Count - 2)]) {
            $parentDN = "OU=$part,$parentDN"
        }
    }
    $dn = "OU=$name,$parentDN"

    if (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'") {
        Write-Output "Exists:  $dn"
    }
    elseif ($PSCmdlet.ShouldProcess($dn, 'Create OU')) {
        New-ADOrganizationalUnit -Name $name -Path $parentDN -ProtectedFromAccidentalDeletion $true
        Write-Output "Created: $dn"
    }
}