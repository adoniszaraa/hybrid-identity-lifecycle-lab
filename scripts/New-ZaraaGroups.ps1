[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $RoleMapPath       = "$PSScriptRoot\..\config\role-map.csv",
    [string] $DomainLocalPath   = "$PSScriptRoot\..\config\domain-local-groups.csv"
)

$domainDN   = (Get-ADDomain).DistinguishedName
$roleOU     = "OU=Role,OU=Groups,OU=Zaraa Health,$domainDN"
$domainLocalOU = "OU=Domain Local,OU=Groups,OU=Zaraa Health,$domainDN"

# Role groups: every distinct group named in the role map
$roleGroups = Import-Csv $RoleMapPath | ForEach-Object { $_.Groups -split ';' } | Sort-Object -Unique

foreach ($name in $roleGroups) {
    if (Get-ADGroup -Filter "Name -eq '$name'") {
        Write-Output "Exists:  $name"
    }
    elseif ($PSCmdlet.ShouldProcess($name, 'Create global security group')) {
        New-ADGroup -Name $name -SamAccountName $name -GroupScope Global -GroupCategory Security `
            -Path $roleOU -Description 'Role group. Members are users, managed by Script-ZaraaJML.ps1.'
        Write-Output "Created: $name"
    }
}

# Domain local groups, and the global role groups nested inside them
foreach ($rg in Import-Csv $DomainLocalPath) {
    if (Get-ADGroup -Filter "Name -eq '$($rg.Name)'") {
        Write-Output "Exists:  $($rg.Name)"
    }
    elseif ($PSCmdlet.ShouldProcess($rg.Name, 'Create domain local security group')) {
        New-ADGroup -Name $rg.Name -SamAccountName $rg.Name -GroupScope DomainLocal -GroupCategory Security `
            -Path $domainLocalOU -Description $rg.Description
        Write-Output "Created: $($rg.Name)"
    }

    $currentMembers = Get-ADGroupMember -Identity $rg.Name -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name

    foreach ($member in $rg.Members -split ';') {
        if ($currentMembers -contains $member) { continue }
        if ($PSCmdlet.ShouldProcess($rg.Name, "Add member $member")) {
            Add-ADGroupMember -Identity $rg.Name -Members $member
            Write-Output "Nested:  $member -> $($rg.Name)"
        }
    }
}