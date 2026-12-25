$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Xiaomi Notification Manager'
$root = [Environment]::CurrentDirectory
$nameZip = 'platform-tools_r37.0.3-win.zip'
$zipPath = Join-Path $root $nameZip
$oldZip = Join-Path $root 'platform-tools-latest-windows.zip'
$adbFiles = @('AdbWinApi.dll','AdbWinUsbApi.dll','adb.exe')
$gms = 'com.google.android.gms'
$key = 'MILLET_NO_RESTRICT_APP'
$settings = 'settings --user 0'
$packages = @{}
foreach ($entry in $catalog.apps.PSObject.Properties) { $packages[$entry.Name] = $entry.Value }
$packages['com.paypal.android.p2pmobile'] = 'PayPal'
$packages['com.google.android.gsf'] = 'Google Services Framework'

function Screen($caption) {
    Clear-Host
    Write-Host ('==== ' + $caption + ' ====') -ForegroundColor Cyan
}
function Find-Adb {
    foreach ($dir in @($root, (Join-Path $root 'platform-tools'), (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools'))) {
        $exe = Join-Path $dir 'adb.exe'
        if ([IO.File]::Exists($exe) -and [IO.File]::Exists((Join-Path $dir $adbFiles[0])) -and [IO.File]::Exists((Join-Path $dir $adbFiles[1]))) { return $exe }
    }
    $exe = Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe -and $exe.Source -ne (Join-Path $root 'platform-tools\adb.exe')) { return $exe.Source }
    return $null
}
function Download-Adb($path) {
    $request = [Net.WebRequest]::Create('https://dl.google.com/android/repository/' + $nameZip)
    $request.Timeout = 120000
    $response = $request.GetResponse()
    try {
        $source = $response.GetResponseStream()
        $file = [IO.File]::Create($path)
        $buf = New-Object byte[] 65536
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $total = 8188601
        try {
            while (($n = $source.Read($buf,0,$buf.Length)) -gt 0) {
                $file.Write($buf,0,$n)
                $percent = [math]::Min(100,[math]::Floor(100*$file.Length/$total))
                $speed = $file.Length / 1KB / [math]::Max(0.001,$clock.Elapsed.TotalSeconds)
                Write-Progress 'Downloading Platform Tools 37.0.3' ('{0}%  {1:N0} KB/s' -f $percent,$speed) -PercentComplete $percent
            }
        } finally { $file.Dispose() }
    } finally {
        $response.Dispose()
        Write-Progress 'Downloading Platform Tools 37.0.3' -Completed
    }
}
function Setup-Adb {
    $archive = $zipPath
    if (![IO.File]::Exists($archive) -and [IO.File]::Exists($oldZip)) { $archive = $oldZip }
    $stage = Join-Path $root ('.adb-setup.' + [guid]::NewGuid())
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        if (![IO.File]::Exists($archive)) {
            $archive = Join-Path $stage $nameZip
            Download-Adb $archive
        }
        if ((Get-FileHash -LiteralPath $archive).Hash -ne '89d108360a3bf2924d3bea837239edaccc22fd6ff5befd3787c4348a9fe4f09d') {
            throw ('ZIP checksum mismatch. Use ' + $nameZip)
        }
        if ($archive -ne $oldZip -and $archive -ne $zipPath) {
            [IO.File]::Move($archive,$zipPath)
            $archive = $zipPath
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($archive)
        $files = $adbFiles
        try {
            foreach ($file in $files) {
                $entry = $zip.GetEntry('platform-tools/' + $file)
                if (!$entry -or !$entry.Length) { throw ('Invalid Windows ZIP. Missing ' + $file) }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $stage $file))
            }
        } finally { $zip.Dispose() }
        $destination = Join-Path $root 'platform-tools'
        [void][IO.Directory]::CreateDirectory($destination)
        foreach ($file in $files) {
            $path = Join-Path $destination $file
            if (![IO.File]::Exists($path)) { [IO.File]::Move((Join-Path $stage $file),$path) }
        }
        Write-Host 'ADB extracted. Scanning for your phone...' -ForegroundColor Green
    } finally { Remove-Item -LiteralPath $stage -Recurse -Force }
}
function Adb([string]$arguments) {
    $process = New-Object Diagnostics.Process
    $process.StartInfo.FileName = $adbPath
    $process.StartInfo.Arguments = $arguments
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    try {
        [void]$process.Start()
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(20000)) {
            $process.Kill()
            throw 'ADB timed out. Reconnect the phone.'
        }
        $text = $output.GetAwaiter().GetResult() -replace '\r?\n\z',''
        if ($process.ExitCode -ne 0 -or $text -match '^\s*(Permission denial|SecurityException|Error:|Can.t find service)') {
            throw 'ADB command failed. Check USB and phone authorization.'
        }
        return $text
    } finally { $process.Dispose() }
}
function Phone([string]$command) {
    # Quote one remote shell argument according to Windows command-line rules.
    $quoted = $command -replace '(\\*)\x22', '$1$1\$&'
    $quoted = $quoted -replace '(\\+)$','$1$1'
    $quote = [char]34
    Adb ('-s ' + $serial + ' shell ' + $quote + $quoted + $quote)
}
function Optional([string]$command) {
    try { Phone $command } catch { '' }
}
function Device {
    $lines = @((Adb 'devices -l') -split '\r?\n' | Where-Object { $_ -and $_ -notmatch '^List of devices|^\*' })
    if ($lines.Count -ne 1) { throw 'Connect exactly one phone by USB.' }
    if ($lines[0] -notmatch '^([A-Za-z0-9_.-]+)\s+device\b' -or $lines[0] -match '^emulator-') {
        throw 'Unlock the phone and allow USB debugging.'
    }
    $id = $Matches[1]
    if ($lines[0] -notmatch '\busb:' -and (Adb '-d get-serialno') -cne $id) { throw 'USB connection unverified.' }
    return $id
}
function Property($name) {
    $pattern = '(?m)^\[' + [regex]::Escape($name) + '\]: \[([^\r\n]*)\]'
    if ($properties -match $pattern) { return $Matches[1] }
    return ''
}
function Connect {
    $script:adbPath = Find-Adb
    if (!$adbPath) { throw 'ADB is required to connect to your phone.' }
    $script:serial = Device
    $script:properties = Phone 'getprop'
    $script:model = Property 'ro.product.model'
    $script:manufacturer = Property 'ro.product.manufacturer'
    $script:code = Property 'ro.product.device'
    $script:build = Property 'ro.mi.os.version.incremental'
    if (!$build) { $script:build = Property 'ro.build.version.incremental' }
    $script:android = Property 'ro.build.version.release'
    $script:api = Property 'ro.build.version.sdk'
    $script:boot = Optional 'cat /proc/sys/kernel/random/boot_id'
}
function Compatible {
    return ($manufacturer -eq 'Xiaomi' -and $model -and $code -and
        $build -cmatch '^OS[0-9]+(\.[0-9]+){2,4}(\.[A-Z0-9]+)?$' -and
        $android -match '^[0-9]+(\.[0-9]+)*$' -and $api -match '^[0-9]+$')
}
function Guard {
    if (!(Compatible)) { throw 'Repair requires a Xiaomi phone with a recognized HyperOS build.' }
    if ((Device) -cne $serial -or $boot -notmatch '^[0-9a-f-]{36}$' -or (Phone 'cat /proc/sys/kernel/random/boot_id') -cne $boot -or (Phone 'am get-current-user') -ne '0') {
        throw 'Check USB, boot identity and main profile before continuing.'
    }
}
function Installed([int]$profileId) {
    $list = @{}
    foreach ($line in (Phone ('pm list packages -U --user ' + $profileId)) -split '\r?\n') {
        if ($line -cmatch '^package:([A-Za-z]\w*(?:\.[A-Za-z]\w*)*)\s+uid:(\d+)$' -and [math]::Floor([long]$Matches[2]/100000) -eq $profileId) {
            $list[$Matches[1]] = $Matches[2]
        }
    }
    if (!$list.Count) { throw 'Could not read installed packages.' }
    return $list
}
function Entries([string]$raw) {
    if ($raw -ceq 'null' -or !$raw.Trim()) { return }
    foreach ($item in $raw.Split(',')) {
        $name = $item.Trim()
        if ($name -cnotmatch '^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)*$') { throw 'Invalid whitelist. Repair stopped.' }
        $name
    }
}
function Read-State {
    $raw = Phone ($settings + ' get system ' + $key)
    if ($raw -match '[\x00-\x1f]') { throw 'Unexpected whitelist format.' }
    $items = @(Entries $raw)
    $dump = Phone 'dumpsys greezer'
    $flags = @([regex]::Matches($dump,'\bmGmsLimitEnabled\s*[:=]\s*(true|false)\b') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $flag = 'Unknown'
    if ($flags.Count -eq 1) { $flag = $flags[0] }
    return [pscustomobject]@{raw=$raw; items=$items; limit=$flag; dump=$dump}
}
function Label($package) {
    if ($packages.ContainsKey($package)) { return $packages[$package] }
    return $package
}
function Runtime($state,$uid) {
    $line = @($state.dump -split '\r?\n' | Where-Object { $_ -match ('\buid\s*[:= ]\s*' + $uid + '\b') -and $_ -notmatch '\d\d:\d\d:\d\d' })
    if ($line -match 'NO_RESTRICT_APP\s*[:=]\s*(false|0)') { return 'Inactive' }
    if ($line -match '\bNO_RESTRICT_APP\b') { return 'Active' }
    return 'Unknown'
}
function Status {
    Screen 'Device status'
    $state = Read-State
    $installed = Installed 0
    Write-Host ('Model         ' + $model + ' / ' + $code)
    Write-Host ('Manufacturer  ' + (Property 'ro.product.manufacturer'))
    Write-Host ('HyperOS       ' + $build)
    Write-Host ('Android       ' + $android + ' / API ' + $api)
    Write-Host ('Uptime        ' + ((Optional 'cat /proc/uptime') -split ' ')[0] + ' seconds')
    $battery = Optional 'dumpsys battery'
    if ($battery -match 'level:\s*(\d+)') { Write-Host ('Battery       ' + $Matches[1] + '%') }
    if ($battery -match 'status:\s*(\d+)') { Write-Host ('Power         ' + @('Unknown','Unknown','Charging','Discharging','Unplugged','Full')[[int]$Matches[1]]) }
    Write-Host ('Profiles      ' + (([regex]::Matches((Optional 'pm list users'),'UserInfo\{\d+') | ForEach-Object { $_.Value.Substring(9) }) -join ', '))
    Write-Host ('Battery saver ' + (Optional 'settings get global low_power'))
    Write-Host ('GMS limiter   ' + $state.limit)
    if ((Compatible) -and $state.limit -ne 'Unknown' -and $installed.ContainsKey($gms)) {
        Write-Host 'Repair support  Supported (settings detected)'
    } else { Write-Host 'Repair support  Unsupported or settings unavailable' }
    if ($installed.ContainsKey($gms)) {
        Write-Host ('Google stored ' + ($state.items -ccontains $gms))
        Write-Host ('Runtime       ' + (Runtime $state $installed[$gms]))
        $service = Optional 'dumpsys activity service com.google.android.gms/.gcm.GcmService | sed -nE ''s/^.*[Cc]onnected[[:space:]]*[:=][[:space:]]*(true|false).*$/\1/p'''
        $connection = 'Unknown'
        if ($service -eq 'true') { $connection = 'Connected' }
        if ($service -eq 'false') { $connection = 'Disconnected' }
        Write-Host ('FCM           ' + $connection)
    } else { Write-Host 'Google Play services missing' -ForegroundColor Red }
    Write-Host 'Delivery unverified. Use option 2 for a real-message test.'
    if ((Read-Host 'Show whitelists? [y/N]') -eq 'y') {
        $doze = Optional 'cmd deviceidle whitelist'
        $all = @($packages.Keys) + $state.items
        foreach ($p in ($all | Sort-Object -Unique)) {
            $stored = 'Not Installed'
            $idle = $stored
            if ($installed.ContainsKey($p)) {
                $stored = if ($state.items -ccontains $p) { 'Have' } else { 'Missing' }
                $idle = if (!$doze) { 'Unknown' } elseif ($doze -match (',' + [regex]::Escape($p) + ',\d+')) { 'Have' } else { 'Missing' }
            }
            Write-Host ('{0,-32} Xiaomi {1,-14} Doze {2}' -f (Label $p),$stored,$idle)
        }
    }
}
function Select-Apps($installed) {
    $filter = Read-Host 'Filter by app name or package (Enter lists all)'
    $options = @($installed.Keys | Where-Object { ((Label $_) + ' ' + $_).IndexOf($filter,[StringComparison]::OrdinalIgnoreCase) -ge 0 } | Sort-Object)
    for ($i=0; $i -lt $options.Count; $i++) {
        Write-Host ('{0,3} {1}  {2}' -f ($i+1),(Label $options[$i]),$options[$i])
    }
    $inputList = Read-Host 'Enter numbers separated by spaces (Enter cancels)'
    foreach ($n in $inputList -split '[ ,]+' ) {
        if (!$n) { continue }
        if ($n -notmatch '^\d+$' -or [int]$n -lt 1 -or [int]$n -gt $options.Count) { throw 'Choose a listed number.' }
        $options[[int]$n-1]
    }
}
function App-Info($state,$p,$uid,$userId) {
    $data = Optional ('dumpsys package ' + $p + ' | sed -n ''/^ *User ' + $userId + ':/,/^ *User [0-9][0-9]*:/ { /android.permission.POST_NOTIFICATIONS:/p; /^ *User ' + $userId + ':/p; }''')
    $ops = Optional ('cmd appops get --user ' + $userId + ' ' + $p)
    $permission = 'Unknown'
    if ($data -match 'POST_NOTIFICATIONS: granted=true') { $permission = 'Allowed' }
    if ($data -match 'POST_NOTIFICATIONS: granted=false|\benabled=[234]\b' -or $ops -match 'POST_NOTIFICATION:\s*(ignore|deny)') { $permission = 'Blocked' }
    $stored = if ($userId -ne 0) { 'Unknown' } elseif ($state.items -ccontains $p) { 'Present' } else { 'Missing' }
    $runtime = Runtime $state $uid
    $status = 'Review'
    $frozen = 'Unknown'
    if ($state.dump -match ('(?m)\buid\s*[:= ]\s*' + $uid + '\b[^\r\n]*?\bfrozen\s*[:=]\s*(true|false)')) { $frozen = $Matches[1] }
    if ($permission -eq 'Allowed' -and $stored -eq 'Present' -and $runtime -eq 'Active' -and $frozen -eq 'false') { $status = 'Ready' }
    if ($frozen -eq 'true') { $status = 'Warning' }
    if ($stored -eq 'Missing' -or $runtime -eq 'Inactive' -or $ops -match 'RUN_(ANY_)?IN_BACKGROUND:\s*(ignore|deny)') { $status = 'Warning' }
    if ($permission -eq 'Blocked') { $status = 'Blocked' }
    return [pscustomobject]@{Name=(Label $p); Package=$p; Profile=$userId; UID=$uid; Notification=$permission; Whitelist=$stored; Runtime=$runtime; Frozen=$frozen; Status=$status}
}
function Apps {
    Screen 'Application notifications'
    $state = Read-State
    $rows = @()
    foreach ($userId in @(0,999)) {
        if ($userId -eq 999 -and (Optional 'pm list users') -notmatch 'UserInfo\{999:') { continue }
        $installed = Installed $userId
        foreach ($p in ($installed.Keys | Sort-Object)) {
            if (!$packages.ContainsKey($p) -and $p -notmatch 'jobplify') { continue }
            $rows += App-Info $state $p $installed[$p] $userId
        }
    }
    while ($true) {
        Screen 'Application notifications'
        Write-Host ('{0,3} {1,-25} {2,-7} {3,-12} {4,-10} {5,-9} {6}' -f 'No.','App','Profile','Notification','Whitelist','Runtime','Status') -ForegroundColor Cyan
        for ($i=0; $i -lt $rows.Count; $i++) {
            $r = $rows[$i]
            $profileName = if ($r.Profile -eq 0) { 'Main' } else { 'Clone' }
            Write-Host ('{0,3} {1,-25} {2,-7} {3,-12} {4,-10} {5,-9} ' -f ($i+1),$r.Name,$profileName,$r.Notification,$r.Whitelist,$r.Runtime) -NoNewline
            $color = @{Review='Cyan';Warning='Yellow';Blocked='Red';Ready='Green'}[$r.Status]
            Write-Host $r.Status -ForegroundColor $color
        }
        $choice = Read-Host 'Enter a row number or app name, + for another app, or Enter for menu'
        if ($choice -and $choice -ne '+' -and $choice -notmatch '^\d+$') {
            $found = @(for ($i=0; $i -lt $rows.Count; $i++) {
                if ($rows[$i].Name -eq $choice -or $rows[$i].Package -eq $choice) { $i+1 }
            })
            if ($found.Count -eq 1) { $choice = $found[0] }
            elseif ($found.Count -gt 1) { $choice = Read-Host ('Choose a profile by row number (' + ($found -join ', ') + ')') }
        }
        if (!$choice) { return }
        if ($choice -eq '+') {
            $id = Read-Host 'Profile (0 main, 999 clone) [0]'
            if ($id -notin @('','0','999')) { continue }
            $installed = Installed ([int]$id)
            foreach ($p in (Select-Apps $installed)) { $rows += App-Info $state $p $installed[$p] ([int]$id) }
            continue
        }
        if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $rows.Count) { continue }
        $r = $rows[[int]$choice-1]
        Screen $r.Name
        $r | Format-List | Out-Host
        Write-Host ('Standby bucket  ' + (Optional ('am get-standby-bucket --user ' + $r.Profile + ' ' + $r.Package)))
        Write-Host ('Doze exemption  ' + ((Optional 'cmd deviceidle whitelist') -match (',' + [regex]::Escape($r.Package) + ',\d+')))
        if ((Read-Host 'Run a real-message test? [y/N]') -eq 'y') {
            $oldBoot = $boot
            $oldSerial = $serial
            $before = Read-State
            Write-Host 'Unplug USB, lock the phone, receive a test message and reconnect.'
            [void](Read-Host 'Press Enter to compare')
            Connect
            if ($serial -cne $oldSerial -or !$boot -or $boot -cne $oldBoot -or (Installed $r.Profile)[$r.Package] -ne $r.UID) { throw 'Phone, boot or app changed. Test cancelled.' }
            $after = Read-State
            foreach ($sample in @($before,$after)) {
                $counter = 'Unknown'
                if ($sample.dump -match ('(?m)\buid\s*[:= ]\s*' + $r.UID + '\b[^\r\n]*?frozenTime\s*[:=]\s*([0-9dhms.]+)')) { $counter = $Matches[1] }
                Write-Host ('Frozen time ' + $counter + ' / runtime ' + (Runtime $sample $r.UID))
            }
            $visible = Read-Host 'Did you see the notification while locked? [y/n/unknown]'
            if ($visible -eq 'y') { Write-Host 'You reported visible delivery for this test.' }
            elseif ($visible -eq 'n') { Write-Host 'You reported no visible notification.' }
            else { Write-Host 'Delivery unverified.' }
            return
        }
    }
}
function Hash([string]$text) {
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','') }
    finally { $algorithm.Dispose() }
}
function Save-Record($kind,$record) {
    $path = Join-Path $folder ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmss.fffffffZ') + '-' + $kind + '.json')
    $payload = $record | ConvertTo-Json -Compress -Depth 5
    $text = @{data=$payload; checksum=(Hash $payload)} | ConvertTo-Json -Compress
    Save-File $path $text
    return $path
}
function Save-File($path,$text) {
    $stream = [IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($text)
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    if ([IO.File]::ReadAllText($path) -cne $text) { throw 'Backup verification failed.' }
}
function Load-Record($path) {
    $file = [IO.File]::ReadAllText($path) | ConvertFrom-Json
    if ((Hash $file.data) -cne $file.checksum) { throw 'Invalid backup checksum.' }
    $record = $file.data | ConvertFrom-Json
    if ($record.serial -cne $serial -or $record.build -cne $build -or $record.user -ne 0) { throw 'Backup belongs to another device or firmware.' }
    return $record
}
# Named backups use the same UTF-8 format as Ubuntu. Keep the exact whitelist spacing.
function Read-Named($path) {
    $text = [IO.File]::ReadAllText($path)
    $pattern = '\A([a-fA-F0-9]{64})\n(XNB1\|([^|\r\n]+)\|([^|\r\n]+)\|0\|([A-Za-z0-9][A-Za-z0-9 _-]{0,47})\|(true|false)\|([^|\r\n]*))\n\z'
    if ($text -cnotmatch $pattern) { throw 'Invalid backup format.' }
    $checksum = $Matches[1]
    $payload = $Matches[2]
    $deviceId = $Matches[3]
    $firmware = $Matches[4]
    $label = $Matches[5]
    $flag = $Matches[6]
    $list = $Matches[7]
    if ((Hash $payload) -ne $checksum) { throw 'Backup checksum mismatch.' }
    if ($deviceId -cne $serial -or $firmware -cne $build) { throw 'Backup belongs to a different phone or firmware.' }
    [void](Entries $list)
    return [pscustomobject]@{name=$label; raw=$list; limit=$flag}
}
function Save-Named($directory) {
    $label = 'Backup ' + [DateTime]::Now.ToString('yyyy-MM-dd HH-mm-ss')
    $path = Join-Path $directory ($label + '.xnb')
    while (Test-Path -LiteralPath $path) {
        $label = (Read-Host 'Backup already exists. Enter a different name (Enter cancels)').TrimEnd()
        if (!$label) { return }
        if ($label -cnotmatch '^[A-Za-z0-9][A-Za-z0-9 _-]{0,47}$') { throw 'Start with a letter or number. Use up to 48 letters, numbers, spaces, hyphens or underscores.' }
        $path = Join-Path $directory ($label + '.xnb')
    }
    Guard
    $current = Read-State
    if ($current.limit -eq 'Unknown') { throw 'GMS limiter state unknown.' }
    $payload = 'XNB1|' + $serial + '|' + $build + '|0|' + $label + '|' + $current.limit + '|' + $current.raw
    $text = (Hash $payload).ToLowerInvariant() + [char]10 + $payload + [char]10
    Save-File $path $text
    $saved = Read-Named $path
    if ($saved.name -cne $label -or $saved.raw -cne $current.raw -or $saved.limit -cne $current.limit) { throw 'Backup verification failed.' }
    Write-Host ('Backup saved ' + $label) -ForegroundColor Green
    Write-Host $path
}
function Select-Named($directory) {
    $choices = @()
    foreach ($file in (Get-ChildItem -LiteralPath $directory -File -Filter '*.xnb' | Sort-Object Name)) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        try { $record = Read-Named $file.FullName } catch {
            Write-Host ('Skipped unreadable or incompatible backup ' + $file.Name) -ForegroundColor Yellow
            continue
        }
        $choices += $file.FullName
        Write-Host ('[{0}] {1:yyyy-MM-dd HH:mm:ss}  {2}' -f $choices.Count,$file.LastWriteTime,$record.name)
    }
    if (!$choices.Count) { throw 'No compatible named backups. Use option 4 then 1 to create one.' }
    $number = Read-Host 'Backup number (Enter cancels)'
    if (!$number) { return }
    if ($number -notmatch '^\d{1,6}$' -or [int]$number -lt 1 -or [int]$number -gt $choices.Count) { throw 'Invalid backup number.' }
    return Read-Named $choices[[int]$number-1]
}
function Files($kind) {
    Get-ChildItem -LiteralPath $folder -Filter ('*-' + $kind + '.json') -File | Sort-Object Name -Descending
}
function Merge-List([string]$raw,$extra) {
    $items = @(Entries $raw)
    foreach ($p in $extra) {
        if ($items -ccontains $p) { continue }
        if (!$items.Count) { $raw = $p } else { $raw += ', ' + $p }
        $items += $p
    }
    return $raw
}
function Restore-List($raw,$record) {
    if ($raw -ceq $record.target) { return $record.original }
    if ($record.original -ceq $record.target) { return $raw }
    $prior = @(Entries $record.original)
    $after = @(Entries $record.target)
    $added = @($after | Where-Object { $prior -cnotcontains $_ })
    $removed = @($prior | Where-Object { $after -cnotcontains $_ })
    if ($raw -ceq 'null') { $raw = '' }
    $remaining = @($raw.Split(',') | Where-Object { $added -cnotcontains $_.Trim() })
    $result = ($remaining -join ',').TrimStart()
    if (!$result) { $result = if ($record.original -ceq 'null') { 'null' } else { '' } }
    return Merge-List $result $removed
}
function Write-Changes($state,$target,$limit) {
    if ($limit -notin @('true','false')) { throw 'Invalid limiter state.' }
    [void](Entries $target)
    if ($state.raw -ceq $target -and $state.limit -eq $limit) { Write-Host 'Already configured.'; return }
    $record = @{serial=$serial; build=$build; user=0; boot=$boot; original=$state.raw; target=$target; oldLimit=$state.limit; newLimit=$limit}
    $path = Save-Record 'backup' $record
    Write-Host ("Settings backup " + $path)
    foreach ($field in @('limit','raw')) {
        $value = if ($field -eq 'limit') { $limit } else { $target }
        if ($state.$field -ceq $value) { continue }
        Guard
        $latest = Read-State
        if ($latest.raw -cne $state.raw -or $latest.limit -ne $state.limit) { throw 'Settings changed. Stopped before writing.' }
        $marker = $path + '.' + $field
        [IO.File]::WriteAllText($marker,'attempted')
        if ($field -eq 'limit') {
            $action = if ($limit -eq 'true') { 'enable' } else { 'disable' }
            [void](Phone ('dumpsys greezer IM GMS ' + $action))
        } elseif ($target -ceq 'null') {
            [void](Phone ($settings + ' delete system ' + $key))
        } else {
            [void](Entries $target)
            [void](Phone ($settings + ' put system ' + $key + ' ''' + $target + ''''))
        }
        $actual = Read-State
        if ($actual.$field -ceq $state.$field) { [IO.File]::WriteAllText(($marker + '.failed'),'unchanged') }
        $state.$field = $value
        if ($actual.raw -cne $state.raw -or $actual.limit -ne $state.limit) { throw 'Verification failed. Review backup before retrying.' }
        Write-Host ($field + ' verified') -ForegroundColor Green
    }
}
function Repair($mode) {
    Guard
    $directory = Join-Path $root 'backup'
    $deviceFolder = (Hash $serial) + '-0'
    $folder = Join-Path $directory $deviceFolder
    $previous = Join-Path $env:LOCALAPPDATA ('XiaomiNotify\' + $deviceFolder)
    if (!(Test-Path -LiteralPath $folder) -and (Test-Path -LiteralPath $previous)) {
        [void][IO.Directory]::CreateDirectory($folder)
        foreach ($file in (Get-ChildItem -LiteralPath $previous -File)) {
            if ($file.Name -match '-(selection|backup)\.json(\.(raw|limit)(\.failed)?)?$') {
                [IO.File]::Copy($file.FullName,(Join-Path $folder $file.Name),$false)
            }
        }
        $oldNamed = Join-Path $previous 'backup'
        if (Test-Path -LiteralPath $oldNamed) {
            foreach ($file in (Get-ChildItem -LiteralPath $oldNamed -File -Filter '*.xnb')) {
                $destination = Join-Path $directory $file.Name
                if (![IO.File]::Exists($destination)) { [IO.File]::Copy($file.FullName,$destination,$false) }
            }
        }
    }
    Write-Host "Backup includes the Xiaomi whitelist and GMS limiter only. Photos and files are untouched."
    Write-Host ("Saved on this PC " + $folder)
    [void][IO.Directory]::CreateDirectory($folder)
    $lock = [IO.File]::Open((Join-Path $folder 'lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $state = Read-State
        if ($state.limit -eq 'Unknown') { throw 'This firmware did not report a clear Greezer GMS limiter state. Repair stopped.' }
        if ($build -ne 'OS4.0.5.0.XOBCNXM' -or $code -ne 'haotian') {
            Write-Host 'This build may handle background protection differently. Check runtime status after repair.' -ForegroundColor Yellow
        }
        $limit = 'false'
        if ($mode -in @("save-named","apply-named")) {
            [void][IO.Directory]::CreateDirectory($directory)
            Write-Host ("Named backups " + $directory)
            if ($mode -eq "save-named") { Save-Named $directory; return }
            Write-Host "    Last updated (local)  Backup name"
            $record = Select-Named $directory
            if (!$record) { return }
            $target = $record.raw
            $limit = $record.limit
            Write-Host ("Apply backup " + $record.name)
            Write-Host ("Current whitelist  " + $state.raw)
            Write-Host ("Saved whitelist    " + $target)
            Write-Host "Applying this backup replaces the entire Xiaomi whitelist and restores the saved limiter setting." -ForegroundColor Yellow
        } elseif ($mode -eq "4") {
            $backups = @(Files 'backup')
            if (!$backups.Count) { throw 'No backups for this phone.' }
            for ($i=0; $i -lt $backups.Count; $i++) { Write-Host (($i+1).ToString() + '  ' + $backups[$i].Name) }
            $number = Read-Host 'Backup number (Enter for latest)'
            if (!$number) { $number = '1' }
            if ($number -notmatch '^\d+$' -or [int]$number -lt 1 -or [int]$number -gt $backups.Count) { throw 'Invalid backup number.' }
            $path = $backups[[int]$number-1].FullName
            $record = Load-Record $path
            $target = $state.raw
            $limit = $state.limit
            if ([IO.File]::Exists($path + '.raw') -and ![IO.File]::Exists($path + '.raw.failed')) { $target = Restore-List $state.raw $record }
            if ([IO.File]::Exists($path + '.limit') -and ![IO.File]::Exists($path + '.limit.failed') -and $state.limit -eq $record.newLimit) { $limit = $record.oldLimit }
            Write-Host ('Current whitelist  ' + $state.raw)
            Write-Host ('Proposed whitelist ' + $target)
        } else {
            $installed = Installed 0
            if (!$installed.ContainsKey($gms)) { throw 'Google Play services missing.' }
            $wanted = $catalog.quick
            $saved = @(Files 'selection')
            if ($saved.Count) { $wanted = (Load-Record $saved[0].FullName).apps }
            if ($mode -eq '2') { $wanted = @($catalog.apps.PSObject.Properties.Name) }
            if ($mode -eq '3') {
                $wanted = @(Select-Apps $installed)
                if (!$wanted.Count) { return }
            }
            $chosen = @($gms)
            foreach ($p in $wanted) {
                if ($installed.ContainsKey($p) -and $chosen -cnotcontains $p) { $chosen += $p }
            }
            $target = Merge-List $state.raw $chosen
            foreach ($p in $chosen) {
                $change = if ($state.items -ccontains $p) { 'Already stored' } else { 'Add' }
                Write-Host ('{0,-32} {1}' -f (Label $p),$change)
            }
            Write-Host 'Protecting more apps can increase battery use.' -ForegroundColor Yellow
        }
        Write-Host ('GMS limiter ' + $state.limit + ' -> ' + $limit)
        if ($mode -eq '5' -or (Read-Host 'Apply these changes? [y/N]') -ne 'y') { return }
        Write-Changes $state $target $limit
        $final = Read-State
        if ($final.raw -cne $target -or $final.limit -ne $limit) { throw 'Settings changed during verification.' }
        if ($mode -eq "apply-named") { Write-Host "Backup applied and verified." -ForegroundColor Green; return }
        if ($mode -eq '4') { Write-Host 'Restore verified.' -ForegroundColor Green; return }
        $pending = @($chosen | Where-Object { (Runtime $final $installed[$_]) -ne 'Active' })
        if ($pending.Count) {
            Start-Sleep -Seconds 1
            $final = Read-State
            if ($final.raw -cne $target -or $final.limit -ne $limit) { throw 'Settings changed during runtime verification.' }
            $pending = @($chosen | Where-Object { (Runtime $final $installed[$_]) -ne 'Active' })
        }
        [void](Save-Record 'selection' @{serial=$serial; build=$build; user=0; apps=$chosen})
        Write-Host ('Whitelist verified for ' + $chosen.Count + ' apps. Runtime pending ' + $pending.Count)
        Write-Host 'Delivery unverified. Check notification permissions under option 2.'
    } finally { $lock.Dispose() }
}
while ($true) {
    Screen 'Xiaomi Notification Manager'
    try { Connect } catch {
        Write-Host $_.Exception.Message -ForegroundColor Yellow
        if (!$adbPath) {
            if ([IO.File]::Exists($zipPath) -or [IO.File]::Exists($oldZip)) {
                Write-Host '[1] Extract Platform Tools 37.0.3 and scan'
            } else {
                Write-Host '[1] Download Platform Tools 37.0.3, extract ADB and scan'
                Write-Host ('For offline setup, place ' + $nameZip + ' beside this EXE.')
            }
            Write-Host '[2] Rescan (Enter)'
            Write-Host '[0] Exit'
            $action = Read-Host 'Select'
            if ($action -in @('0','q')) { break }
            if ($action -eq '1') {
                try { Setup-Adb } catch {
                    Write-Host $_.Exception.Message -ForegroundColor Red
                    [void](Read-Host 'Press Enter to try again')
                }
            }
            continue
        }
        Write-Host '1. Settings > About phone > Tap OS version repeatedly.'
        Write-Host '2. Additional settings > Developer options > Enable USB debugging.'
        Write-Host '3. Connect USB, unlock your phone and tap Allow.'
        Write-Host '[1] Rescan (Enter)'
        Write-Host '[0] Exit'
        if ((Read-Host 'Select') -in @('0','q')) { break }
        continue
    }
    $region = switch -Regex ($build) { 'CNXM$' {'China'} 'MIXM$' {'Global'} 'EUXM$' {'EEA'} default {'Unknown'} }
    Write-Host ('Device      ' + $model)
    Write-Host ('HyperOS     ' + $build)
    Write-Host ('Android     ' + $android)
    Write-Host ('ROM         ' + $region)
    Write-Host 'Connection  USB Connected'
    Write-Host 'Before making changes, you can back up your current settings with 4 > 1.' -ForegroundColor Red
    Write-Host ''
    Write-Host '[1] Check Device Status'
    Write-Host '[2] Check Application Notifications'
    Write-Host '[3] Fix Notifications'
    Write-Host "[4] Backup Settings"
    Write-Host '[0] Exit'
    $choice = Read-Host 'Select'
    if ($choice -eq '0') { break }
    try {
        if ($choice -eq '1') { Status }
        elseif ($choice -eq '2') { Apps; continue }
        elseif ($choice -eq "4") {
            Screen "Backup Settings"
            Write-Host "[1] Generate Backup of Current Settings"
            Write-Host "[2] Apply Backup"
            Write-Host "[0] Back"
            $mode = Read-Host "Select"
            if ($mode -eq "1") { Repair "save-named" }
            elseif ($mode -eq "2") { Repair "apply-named" }
            else { continue }
        }
        elseif ($choice -eq '3') {
            Screen 'Fix Notifications'
            Write-Host '[1] Quick Repair'
            Write-Host '[2] Repair All Supported Installed Apps'
            Write-Host '[3] Select Applications Manually'
            Write-Host '[4] Restore Previous Configuration'
            Write-Host '[5] Preview Changes'
            Write-Host '[0] Back'
            $mode = Read-Host 'Select'
            if ($mode -notmatch '^[1-5]$') { continue }
            Screen 'Notification repair'
            Repair $mode
        } else { continue }
    } catch { Write-Host $_.Exception.Message -ForegroundColor Red }
    [void](Read-Host 'Press Enter to return to the menu')
}
