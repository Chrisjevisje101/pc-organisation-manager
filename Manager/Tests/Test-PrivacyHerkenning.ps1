$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\Scannen.ps1')
Initialize-ManagerPrivacy (Split-Path $PSScriptRoot -Parent)
$script:ManagerExclude='(?i)(^|\\)(Windows|AppData)(\\|$)'
$t=Join-Path $PSScriptRoot ('privacy-' + [guid]::NewGuid().ToString('N')); $data=Join-Path $t 'data'; [IO.Directory]::CreateDirectory($data)|Out-Null
$a=Join-Path $data 'eerste.txt'; $b=Join-Path $data 'tweede.txt'; [IO.File]::WriteAllText($a,'SYNTHETISCH'); [IO.File]::WriteAllText($b,'TESTGEGEVEN')
$hash=Get-CheckedHash $a; $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $null=$script:ManagerBlockedHashes.Add($hash)
$script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $script:ManagerPrivacyAppendPath=Join-Path $t 'privacy.jsonl'
$result=Find-ManagerDuplicates @($data) (Join-Path $t 'cache.json')
if (!$script:ManagerBlockedPaths.Contains($a) -or !(Test-Path -LiteralPath $script:ManagerPrivacyAppendPath)) { throw 'Uitgesloten testbestand is niet geregistreerd.' }
$script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); Read-ManagerAdditionalPrivacy $script:ManagerPrivacyAppendPath
if (!$script:ManagerBlockedPaths.Contains($a) -or @((Get-SafeCandidates @($data)) | Where-Object FullName -eq $a).Count) { throw 'Uitgesloten testbestand wordt opnieuw aangeboden.' }
[IO.File]::AppendAllText($script:ManagerPrivacyAppendPath,"{ongeldig}`r`n",[Text.UTF8Encoding]::new($false))
try { Read-ManagerAdditionalPrivacy $script:ManagerPrivacyAppendPath; throw 'Beschadigde privacyregistratie geaccepteerd.' } catch { if ($_.Exception.Message -eq 'Beschadigde privacyregistratie geaccepteerd.') { throw } }
'Aanvullende privacyuitsluiting blijft na herstart actief en faalt veilig bij beschadiging.'
