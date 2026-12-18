#Requires -Version 5.1
# AltIdFix core: read users, normalize values and run checks.
# The checks only receive objects, so they can be tested without AD.
# Only Get-AifUser and Get-AifOu need the ActiveDirectory module.

Set-StrictMode -Version Latest

# Suffixes that Entra Connect can't use as UPN suffix
$script:NonRoutableTlds = @('local', 'internal', 'lan', 'corp', 'home', 'localdomain', 'intranet', 'private')

function ConvertTo-AifAddress {
    # "SMTP:Info@Lab.com" -> "info@lab.com"
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    ($Value -replace '^(?i)smtp:', '').Trim().ToLowerInvariant()
}

function New-AifError {
    param([string]$Type, [string]$User, [string]$Attribute, [string]$Value, [string]$Detail)
    [pscustomobject]@{
        Type      = $Type
        User      = $User
        Attribute = $Attribute
        Value     = $Value
        Detail    = $Detail
    }
}

function Get-AifSmtpAddress {
    # Only the smtp: entries of proxyAddresses (the other prefixes aren't mail addresses)
    param($User)
    @($User.ProxyAddresses | Where-Object { $_ -match '^(?i)smtp:' })
}

# ---------------------------------------------------------------- AD access

function ConvertTo-AifOuLabel {
    # "OU=Madrid,OU=Users,DC=lab,DC=local" -> "Users / Madrid"
    param([string]$DistinguishedName)
    $parts = @($DistinguishedName -split '(?<!\\),' | Where-Object { $_ -like 'OU=*' } |
        ForEach-Object { $_.Substring(3) })
    [array]::Reverse($parts)
    $parts -join ' / '
}

function Get-AifOu {
    # First item is the whole domain
    $domainDn = (Get-ADDomain).DistinguishedName
    $list = @([pscustomobject]@{ Label = 'Entire domain'; DistinguishedName = $domainDn })
    $ous = Get-ADOrganizationalUnit -Filter * | ForEach-Object {
        [pscustomobject]@{
            Label             = ConvertTo-AifOuLabel $_.DistinguishedName
            DistinguishedName = $_.DistinguishedName
        }
    } | Sort-Object Label
    $list + @($ous)
}

function Get-AifUser {
    param(
        [Parameter(Mandatory)][string]$SearchBase,
        [bool]$EnabledOnly = $true
    )
    $props = 'mail', 'proxyAddresses', 'userPrincipalName', 'sAMAccountName', 'Enabled'
    $filter = if ($EnabledOnly) { 'Enabled -eq $true' } else { '*' }
    Get-ADUser -Filter $filter -SearchBase $SearchBase -SearchScope Subtree -Properties $props |
        ForEach-Object {
            [pscustomobject]@{
                Sam            = [string]$_.sAMAccountName
                Mail           = [string]$_.mail
                Upn            = [string]$_.userPrincipalName
                ProxyAddresses = @($_.proxyAddresses | ForEach-Object { [string]$_ })
                Enabled        = [bool]$_.Enabled
            }
        }
}

# ---------------------------------------------------------------- checks

function Test-AifDuplicate {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    $errors = New-Object System.Collections.Generic.List[object]

    # sAMAccountName: its own namespace
    $bySam = @{}
    foreach ($u in $Users) {
        $k = $u.Sam.ToLowerInvariant()
        if (-not $k) { continue }
        if (-not $bySam.ContainsKey($k)) { $bySam[$k] = New-Object System.Collections.Generic.List[string] }
        $bySam[$k].Add($u.Sam)
    }
    foreach ($k in $bySam.Keys) {
        if ($bySam[$k].Count -gt 1) {
            foreach ($name in $bySam[$k]) {
                $errors.Add((New-AifError 'Duplicate' $name 'sAMAccountName' $k 'sAMAccountName used by more than one user'))
            }
        }
    }

    # mail and smtp proxyAddresses share one namespace, so a mail can clash with
    # another user's proxy address. The same user repeating a value isn't a clash.
    $byAddr = @{}
    foreach ($u in $Users) {
        $entries = @()
        if ($u.Mail) { $entries += , @('mail', $u.Mail) }
        foreach ($p in (Get-AifSmtpAddress $u)) { $entries += , @('proxyAddresses', $p) }
        foreach ($e in $entries) {
            $k = ConvertTo-AifAddress $e[1]
            if (-not $k) { continue }
            if (-not $byAddr.ContainsKey($k)) { $byAddr[$k] = New-Object System.Collections.Generic.List[object] }
            $byAddr[$k].Add([pscustomobject]@{ User = $u.Sam; Attribute = $e[0]; Raw = $e[1] })
        }
    }
    foreach ($k in $byAddr.Keys) {
        $owners = @($byAddr[$k] | Select-Object -ExpandProperty User -Unique)
        if ($owners.Count -lt 2) { continue }
        # one row per user and attribute, without repeating the same pair
        $seen = @{}
        foreach ($entry in $byAddr[$k]) {
            $id = "$($entry.User)|$($entry.Attribute)"
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $others = ($owners | Where-Object { $_ -ne $entry.User }) -join ', '
            $errors.Add((New-AifError 'Duplicate' $entry.User $entry.Attribute $entry.Raw "Also used by $others"))
        }
    }
    $errors
}

function Test-AifInvalidChar {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    $check = {
        param($user, $attr, $value)
        if ([string]::IsNullOrEmpty($value)) { return }
        if ($value -match '\s') {
            New-AifError 'Invalid char' $user $attr $value 'Contains a space'
        }
        $bad = @([regex]::Matches($value, '[^\x21-\x7E\s]') | ForEach-Object { $_.Value } | Select-Object -Unique)
        if ($bad.Count -gt 0) {
            $list = ($bad | ForEach-Object { '"' + $_ + '"' }) -join ', '
            New-AifError 'Invalid char' $user $attr $value "Character $list not allowed"
        }
    }

    foreach ($u in $Users) {
        & $check $u.Sam 'userPrincipalName' $u.Upn
        & $check $u.Sam 'mail' $u.Mail
        foreach ($p in (Get-AifSmtpAddress $u)) { & $check $u.Sam 'proxyAddresses' $p }
    }
}

function Test-AifFormat {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    foreach ($u in $Users) {
        foreach ($pair in @(@('userPrincipalName', $u.Upn), @('mail', $u.Mail))) {
            $v = $pair[1]
            if ([string]::IsNullOrEmpty($v)) { continue }
            $at = [regex]::Matches($v, '@').Count
            if ($at -ne 1) {
                New-AifError 'Format' $u.Sam $pair[0] $v 'It must contain exactly one "@"'
            }
        }
        foreach ($p in $u.ProxyAddresses) {
            if ($p -notmatch '^[A-Za-z0-9]+:') {
                New-AifError 'Format' $u.Sam 'proxyAddresses' $p 'Missing prefix such as "smtp:"'
            }
        }
    }
}

function Test-AifLength {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    foreach ($u in $Users) {
        if ($u.Sam.Length -gt 20) {
            New-AifError 'Length' $u.Sam 'sAMAccountName' "$($u.Sam.Length) characters" 'Maximum is 20'
        }
    }
}

function Test-AifUpnSuffix {
    # One row per bad suffix, not one per user
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    $bad = @{}
    foreach ($u in $Users) {
        if ($u.Upn -notmatch '^[^@]+@([^@]+)$') { continue }
        $suffix = $Matches[1].ToLowerInvariant()
        $tld = ($suffix -split '\.')[-1]
        if (($suffix -notmatch '\.') -or ($script:NonRoutableTlds -contains $tld)) {
            if (-not $bad.ContainsKey($suffix)) { $bad[$suffix] = 0 }
            $bad[$suffix]++
        }
    }
    foreach ($s in $bad.Keys) {
        New-AifError 'UPN suffix' "($($bad[$s]) users)" 'userPrincipalName' "@$s" 'Suffix not routable'
    }
}

function Get-AifNoMail {
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users)

    foreach ($u in $Users) {
        if ([string]::IsNullOrWhiteSpace($u.Mail)) {
            [pscustomobject]@{ User = $u.Sam; Upn = $u.Upn }
        }
    }
}

function Invoke-AifScan {
    # OnProgress receives (percent, message). Checks are in memory and fast;
    # most of the time goes into reading AD.
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Users,
        [scriptblock]$OnProgress = { param($p, $m) }
    )

    $errors = New-Object System.Collections.Generic.List[object]
    $steps = @(
        @{ Pct = 20; Msg = 'Checking duplicates...'; Run = { Test-AifDuplicate -Users $Users } },
        @{ Pct = 40; Msg = 'Checking characters...'; Run = { Test-AifInvalidChar -Users $Users } },
        @{ Pct = 60; Msg = 'Checking formats...'; Run = { Test-AifFormat -Users $Users } },
        @{ Pct = 75; Msg = 'Checking lengths...'; Run = { Test-AifLength -Users $Users } },
        @{ Pct = 90; Msg = 'Checking UPN suffixes...'; Run = { Test-AifUpnSuffix -Users $Users } }
    )
    foreach ($s in $steps) {
        & $OnProgress $s.Pct $s.Msg
        foreach ($e in @(& $s.Run)) { if ($e) { $errors.Add($e) } }
    }
    & $OnProgress 100 'Done'

    [object[]]$errorArray = $errors.ToArray()
    [object[]]$noMailArray = @(Get-AifNoMail -Users $Users)
    $userCount = [int]$Users.Length

    New-Object psobject -Property @{
        UserCount = $userCount
        Errors    = $errorArray
        NoMail    = $noMailArray
    }
}

Export-ModuleMember -Function Get-AifOu, Get-AifUser, Invoke-AifScan, ConvertTo-AifAddress,
    ConvertTo-AifOuLabel, Test-AifDuplicate, Test-AifInvalidChar, Test-AifFormat,
    Test-AifLength, Test-AifUpnSuffix, Get-AifNoMail
