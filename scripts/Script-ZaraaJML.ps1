[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $HRFeedPath  = "$PSScriptRoot\..\config\hr-feed.csv",
    [string] $RoleMapPath = "$PSScriptRoot\..\config\role-map.csv",
    [string] $UpnSuffix   = 'zaraainc.com',
    [string] $LogPath     = "$PSScriptRoot\..\logs"
)

$domainDN   = (Get-ADDomain).DistinguishedName
$rootOU     = "OU=Zaraa Health,$domainDN"
$disabledOU = "OU=Users,OU=Disabled,$rootOU"
$roleMap    = Import-Csv $RoleMapPath
$log        = [System.Collections.Generic.List[object]]::new()
New-Item -ItemType Directory -Path $LogPath -Force -WhatIf:$false | Out-Null

# ---------- Helper functions (lookups and logging only, no changes to AD) ----------

function Get-RoleGroup ([string] $Department, [string] $Title) {
    $match = $roleMap | Where-Object { $_.Department -eq $Department -and $_.Title -eq $Title }
    if ($match) { $match.Groups -split ';' }
}

function New-UniqueSam ([string] $FirstName, [string] $LastName) {
    $base = ($FirstName.Substring(0, 1) + $LastName).ToLower() -replace '[^a-z0-9]', ''
    if ($base.Length -gt 18) { $base = $base.Substring(0, 18) }
    $candidate = $base
    $n = 2
    while (Get-ADUser -Filter "SamAccountName -eq '$candidate'") { $candidate = "$base$n"; $n++ }
    $candidate
}

function New-UniqueUpn ([string] $FirstName, [string] $LastName) {
    $base = "$FirstName.$LastName".ToLower() -replace '[^a-z0-9.]', ''
    $candidate = "$base@$UpnSuffix"
    $n = 2
    while (Get-ADUser -Filter "UserPrincipalName -eq '$candidate'") { $candidate = "$base$n@$UpnSuffix"; $n++ }
    $candidate
}

function New-TempPassword {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%*'
    do {
        $password = -join (1..16 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
    } until ($password -cmatch '[A-Z]' -and $password -cmatch '[a-z]' -and $password -match '\d')
    $password
}

function Write-JmlLog ([string] $EmployeeID, [string] $Action, [string] $Detail) {
    $log.Add([pscustomobject]@{
        Time       = Get-Date -Format s
        EmployeeID = $EmployeeID
        Action     = $Action
        Detail     = $Detail
        WhatIf     = [bool] $WhatIfPreference
    })
    Write-Output ('{0,-7} {1}  {2}' -f $Action, $EmployeeID, $Detail)
}

# ---------- Main loop ----------

foreach ($row in Import-Csv $HRFeedPath) {
    $id     = $row.EmployeeID
    $user   = Get-ADUser -Filter "EmployeeID -eq '$id'" -Properties Department, Title, MemberOf
    $target = "OU=$($row.Department),OU=$($row.Site),OU=Users,$rootOU"
    $groups = @(Get-RoleGroup -Department $row.Department -Title $row.Title)

    if ($row.Status -eq 'Active' -and -not $user) {
        # ---------- JOINER ----------
        if ($groups.Count -eq 0) { Write-JmlLog $id 'Error' "No role mapping for $($row.Department) / $($row.Title)"; continue }

        $sam  = New-UniqueSam -FirstName $row.FirstName -LastName $row.LastName
        $upn  = New-UniqueUpn -FirstName $row.FirstName -LastName $row.LastName
        $name = "$($row.FirstName) $($row.LastName)"

        if ($PSCmdlet.ShouldProcess("$name ($id)", 'Create user and add role groups')) {
            $newUser = @{
                Name                  = $name
                GivenName             = $row.FirstName
                Surname               = $row.LastName
                DisplayName           = $name
                SamAccountName        = $sam
                UserPrincipalName     = $upn
                EmployeeID            = $id
                Department            = $row.Department
                Title                 = $row.Title
                Office                = $row.Site
                Path                  = $target
                AccountPassword       = ConvertTo-SecureString (New-TempPassword) -AsPlainText -Force
                ChangePasswordAtLogon = $true
                Enabled               = $true
            }
            New-ADUser @newUser
            foreach ($g in $groups) { Add-ADGroupMember -Identity $g -Members $sam }

            if ($row.ManagerID) {
                $manager = Get-ADUser -Filter "EmployeeID -eq '$($row.ManagerID)'"
                if ($manager) { Set-ADUser -Identity $sam -Manager $manager }
            }
        }
        Write-JmlLog $id 'Joiner' "$sam ($upn) in $($row.Site)/$($row.Department), groups: $($groups -join ', ')"
    }
    elseif ($row.Status -eq 'Active' -and $user) {
        # ---------- MOVER (or no change) ----------
        if (-not $user.Enabled) { Write-JmlLog $id 'Review' "$($user.SamAccountName) is disabled but Active in HR (possible rehire). Not changed."; continue }

        $currentOU = $user.DistinguishedName -replace '^CN=.+?(?<!\\),', ''
        $isMover   = ($user.Department -ne $row.Department) -or ($user.Title -ne $row.Title) -or ($currentOU -ne $target)
        if (-not $isMover) { continue }
        if ($groups.Count -eq 0) { Write-JmlLog $id 'Error' "No role mapping for $($row.Department) / $($row.Title)"; continue }

        $currentRoleGroups = @($user.MemberOf | Where-Object { $_ -like '*,OU=Role,OU=Groups,*' } | ForEach-Object { (Get-ADGroup -Identity $_).Name })
        $toRemove = @($currentRoleGroups | Where-Object { $_ -notin $groups })
        $toAdd    = @($groups | Where-Object { $_ -notin $currentRoleGroups })

        if ($PSCmdlet.ShouldProcess("$($user.SamAccountName) ($id)", 'Update attributes, OU and role groups')) {
            Set-ADUser -Identity $user -Department $row.Department -Title $row.Title -Office $row.Site
            foreach ($g in $toRemove) { Remove-ADGroupMember -Identity $g -Members $user.SamAccountName -Confirm:$false }
            foreach ($g in $toAdd)    { Add-ADGroupMember -Identity $g -Members $user.SamAccountName }
            if ($currentOU -ne $target) { Move-ADObject -Identity $user.DistinguishedName -TargetPath $target }
        }
        Write-JmlLog $id 'Mover' "$($user.SamAccountName) to $($row.Site)/$($row.Department)/$($row.Title). Removed: $($toRemove -join ', '). Added: $($toAdd -join ', ')"
    }
    elseif ($row.Status -eq 'Terminated' -and $user -and $user.Enabled) {
        # ---------- LEAVER ----------
        $allGroups = @($user.MemberOf | ForEach-Object { (Get-ADGroup -Identity $_).Name })

        if ($PSCmdlet.ShouldProcess("$($user.SamAccountName) ($id)", 'Disable, remove all groups, move to Disabled OU')) {
            $backup = Join-Path $LogPath "leaver-groups-$($user.SamAccountName)-$(Get-Date -Format yyyyMMdd).csv"
            $allGroups | ForEach-Object { [pscustomobject]@{ SamAccountName = $user.SamAccountName; Group = $_ } } |
                Export-Csv -Path $backup -NoTypeInformation

            Disable-ADAccount -Identity $user
            foreach ($g in $allGroups) { Remove-ADGroupMember -Identity $g -Members $user.SamAccountName -Confirm:$false }
            Set-ADUser -Identity $user -Description "Disabled $(Get-Date -Format yyyy-MM-dd) by Script-ZaraaJML.ps1 (HR termination)"
            Set-ADUser -Identity $user -Clear manager
            Move-ADObject -Identity $user.DistinguishedName -TargetPath $disabledOU
        }
        Write-JmlLog $id 'Leaver' "$($user.SamAccountName) disabled, removed from $($allGroups.Count) groups, moved to Disabled"
    }
}

# ---------- Save the run log (also on -WhatIf runs, as a record of what would happen) ----------
if ($log.Count -gt 0) {
    $log | Export-Csv -Path (Join-Path $LogPath "jml-$(Get-Date -Format yyyyMMdd-HHmmss).csv") -NoTypeInformation -WhatIf:$false
}
else {
    Write-Output 'No changes needed. AD already matches the HR feed.'
}