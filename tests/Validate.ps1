$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot -Parent
$Files = @(Get-ChildItem $Root -Filter '*.ps1') + @(Get-ChildItem (Join-Path $Root 'Individual Scripts') -File)
foreach ($File in $Files) {
    $Tokens = $null
    $Errors = $null
    $Ast = [System.Management.Automation.Language.Parser]::ParseFile($File.FullName, [ref]$Tokens, [ref]$Errors)
    if ($Errors) { throw "$($File.Name): $($Errors -join '; ')" }
    # Compile the literal protection patterns without executing the scripts.
    $Assignments = $Ast.FindAll({ param($Node)
        $Node -is [System.Management.Automation.Language.AssignmentStatementAst]
    }, $true)
    foreach ($Assignment in $Assignments) {
        if ($Assignment.Left.Extent.Text -match '(WhitelistedApps|NonRemovable)$') {
            $Literal = $Assignment.Right.Extent.Text
            if ($Literal.StartsWith("'")) {
                $Pattern = [regex]::new($Literal.Trim("'"))
                if (!$Pattern.IsMatch('Microsoft.WindowsStore') -and !$Pattern.IsMatch('Microsoft.Windows.ShellExperienceHost')) {
                    throw "Protection pattern does not protect expected packages in $($File.Name)"
                }
            }
        }
    }
}
. (Join-Path $Root 'StabilityFunctions.ps1')
$Pattern = ConvertTo-AppListPattern @('Microsoft.WindowsStore', '*Nvidia*', '\.NET', '')
if ('Microsoft.WindowsStore' -notmatch $Pattern -or
    'NVIDIACorp.ControlPanel' -notmatch $Pattern -or
    'Microsoft.NET.Native.Framework' -notmatch $Pattern -or
    'MicrosoftXWindowsStore' -match $Pattern) {
    throw 'App list matching must preserve legacy entries and treat package names literally.'
}
if ('Microsoft.WindowsStore' -match (ConvertTo-AppListPattern @('', '*'))) {
    throw 'An empty app list must match no packages.'
}

# The Start tile actions apply only to Windows 10 client builds.
$script:MockOS = [pscustomobject]@{ Caption = 'Microsoft Windows 10 Pro'; ProductType = 1; BuildNumber = '19045' }
function Get-CimInstance { $script:MockOS }
if (!(Test-LegacyStartMenu)) { throw 'Windows 10 should offer the legacy Start menu actions.' }
$script:MockOS.Caption = 'Microsoft Windows 11 Pro'
$script:MockOS.BuildNumber = '26300'
if (Test-LegacyStartMenu) { throw 'Windows 11 should skip the legacy Start menu actions.' }
Remove-Item Function:\Get-CimInstance

# Mock Windows commands: validate restore-point success and throttle handling without changing the host.
$script:Created = $false
function Get-ComputerRestorePoint {
    [pscustomobject]@{ SequenceNumber = 1; Description = 'Existing' }
    if ($script:Created) { [pscustomobject]@{ SequenceNumber = 2; Description = 'Test' } }
}
function Checkpoint-Computer { $script:Created = $true }
function Read-Host { throw 'Unexpected confirmation requested' }
Create-RestorePoint -Description 'Test'
$script:Created = $false
function Checkpoint-Computer { }
function Read-Host { 'No' }
$Rejected = $false
try { Create-RestorePoint -Description 'Test' } catch {
    if ($_.Exception.Message -ne 'User cancelled due to missing restore point.') { throw }
    $Rejected = $true
}
if (!$Rejected) { throw 'A skipped restore point was incorrectly reported as successful.' }
# Ensure installer failures do not report success.
function Test-Path { $true }
function Stop-Process { }
function Start-Process { [pscustomobject]@{ ExitCode = 5 } }
$Rejected = $false
try { UninstallOneDrive } catch {
    if ($_.Exception.Message -ne 'OneDrive uninstall failed with exit code 5.') { throw }
    $Rejected = $true
}
if (!$Rejected) { throw 'A failed OneDrive uninstaller was accepted.' }
Write-Host 'Parsing and safety regression checks passed.'
