<#
.SYNOPSIS
    Drive the UART and SPI bridge over the FTDI serial port.

.DESCRIPTION
    Speaks the three byte protocol implemented in rtl/uart_cmd.v:

        0x01 addr data    write one register
        0x02 addr         read one register, the device replies with one byte

    Uses System.IO.Ports, so no module install and no Python are needed. See
    docs/bringup.md for the full runbook and what each stage should print.

.PARAMETER Port
    Serial port name, for example COM5. Required for every action except list.

.PARAMETER Action
    list      show the serial ports on this machine
    whoami    read WHO_AM_I, expect 0x5A
    read      read one register
    write     write one register, then read it back
    dump      read registers 0x00 to 0x03
    selftest  run the six stage register test and exit non zero on failure

.PARAMETER Address
    Register address 0x00 to 0x7F. Accepts 3 or 0x03.

.PARAMETER Value
    Byte to write, 0 to 255. Accepts 165 or 0xA5.

.PARAMETER Baud
    Baud rate, default 115200, which is what bridge_top defaults to.

.EXAMPLE
    .\uart_host.ps1 -Action list

.EXAMPLE
    .\uart_host.ps1 -Port COM5 -Action selftest

.EXAMPLE
    .\uart_host.ps1 -Port COM5 -Action write -Address 0x03 -Value 0xA5
#>
[CmdletBinding()]
param(
    [string]$Port,
    [ValidateSet('list', 'whoami', 'read', 'write', 'dump', 'selftest')]
    [string]$Action = 'list',
    [string]$Address,
    [string]$Value,
    [int]$Baud = 115200
)

$ErrorActionPreference = 'Stop'

function Convert-ToByte {
    param([string]$Text, [string]$What)
    if (-not $Text) { throw "missing -$What" }
    if ($Text -match '^0[xX]([0-9a-fA-F]{1,2})$') {
        $number = [Convert]::ToInt32($Matches[1], 16)
    }
    elseif ($Text -match '^[0-9]{1,3}$') {
        $number = [int]$Text
    }
    else {
        throw "$What must look like 0x1A or 26, got '$Text'"
    }
    if ($number -lt 0 -or $number -gt 255) { throw "$What must be 0 to 255, got $number" }
    return [byte]$number
}

function Open-Bridge {
    param([string]$Name, [int]$BaudRate)
    if (-not $Name) {
        throw 'pass -Port COM5; run -Action list to see the ports'
    }
    $serial = New-Object System.IO.Ports.SerialPort
    $serial.PortName = $Name
    $serial.BaudRate = $BaudRate
    $serial.Parity = [System.IO.Ports.Parity]::None
    $serial.DataBits = 8
    $serial.StopBits = [System.IO.Ports.StopBits]::One
    $serial.Handshake = [System.IO.Ports.Handshake]::None
    $serial.ReadTimeout = 2000
    $serial.WriteTimeout = 1000
    # keep the modem control lines idle, they are not used on channel B
    $serial.DtrEnable = $false
    $serial.RtsEnable = $false
    $serial.Open()
    Start-Sleep -Milliseconds 50
    $serial.DiscardInBuffer()
    return $serial
}

function Read-Reply {
    param($Serial, [int]$TimeoutMs = 2000)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        if ($Serial.BytesToRead -gt 0) { return [byte]$Serial.ReadByte() }
        Start-Sleep -Milliseconds 5
    }
    throw 'no reply byte within 2 s: check the port, the baud rate, and that the bitstream is loaded'
}

function Write-Register {
    param($Serial, [byte]$Register, [byte]$Data)
    $frame = [byte[]]@(0x01, $Register, $Data)
    $Serial.Write($frame, 0, $frame.Length)
    Start-Sleep -Milliseconds 20
}

function Read-Register {
    param($Serial, [byte]$Register)
    $frame = [byte[]]@(0x02, $Register)
    $Serial.Write($frame, 0, $frame.Length)
    return Read-Reply -Serial $Serial
}

function Send-Raw {
    param($Serial, [byte[]]$Bytes)
    $Serial.Write($Bytes, 0, $Bytes.Length)
    Start-Sleep -Milliseconds 20
}

$script:Checks = @()

function Add-Check {
    param([string]$Step, [string]$Want, [int]$Got, [int]$Expected, [int]$Mask = 0xFF)
    $gotMasked = $Got -band $Mask
    $ok = ($gotMasked -eq $Expected)
    $result = 'FAIL'
    if ($ok) { $result = 'PASS' }
    $script:Checks += [pscustomobject]@{
        Step     = $Step
        Checks   = $Want
        Got      = ('0x{0:X2}' -f $Got)
        Expected = ('0x{0:X2}' -f $Expected)
        Mask     = ('0x{0:X2}' -f $Mask)
        Result   = $result
    }
    return $ok
}

function Show-Ports {
    $names = @([System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object)
    if ($names.Count -eq 0) {
        Write-Host 'No serial ports found.'
        Write-Host 'On Windows the FT2232H channel B needs the FTDI VCP driver. See docs/bringup.md stage 1.'
        return $false
    }
    $rows = @()
    foreach ($name in $names) {
        $description = ''
        try {
            $device = Get-CimInstance Win32_PnPEntity -Filter "Name LIKE '%$name%'" -ErrorAction Stop |
                Select-Object -First 1
            if ($device) { $description = $device.Name }
        }
        catch {
            $description = 'description unavailable'
        }
        $rows += [pscustomobject]@{ Port = $name; Description = $description }
    }
    # Out-Host matters: the caller discards the function's output stream, and a
    # Format-Table result would go with it, printing the hints and no table.
    $rows | Format-Table -AutoSize | Out-Host
    Write-Host 'The bridge is on the FTDI serial port, usually the higher COM number.'
    Write-Host 'Channel A is the programming interface and never appears as a COM port.'
    return $false
}

function Invoke-SelfTest {
    param($Serial)
    $healthy = $true

    $identity = Read-Register -Serial $Serial -Register 0x00
    if (-not (Add-Check 'identity' 'read 0x00, expect 0x5A' $identity 0x5A)) { $healthy = $false }

    Write-Register -Serial $Serial -Register 0x03 -Data 0xA5
    $data = Read-Register -Serial $Serial -Register 0x03
    if (-not (Add-Check 'data round trip' 'write 0x03=0xA5, read back 0xA5' $data 0xA5)) { $healthy = $false }

    Write-Register -Serial $Serial -Register 0x01 -Data 0xFF
    $config = Read-Register -Serial $Serial -Register 0x01
    if (-not (Add-Check 'config mask' 'write 0x01=0xFF, read back 0x03' $config 0x03)) { $healthy = $false }

    $status = Read-Register -Serial $Serial -Register 0x02
    if (-not (Add-Check 'uart traffic flag' 'bit 0 set after uart traffic' $status 0x01 0x01)) { $healthy = $false }
    if (-not (Add-Check 'no spurious errors' 'bits 1 and 3 clear' $status 0x00 0x0A)) { $healthy = $false }

    Send-Raw -Serial $Serial -Bytes ([byte[]]@(0x09))
    $status = Read-Register -Serial $Serial -Register 0x02
    if (-not (Add-Check 'bad opcode' 'send 0x09, bit 3 set' $status 0x08 0x08)) { $healthy = $false }

    Write-Register -Serial $Serial -Register 0x02 -Data 0x08
    $status = Read-Register -Serial $Serial -Register 0x02
    if (-not (Add-Check 'clear on write' 'write 0x02=0x08, bit 3 clear' $status 0x00 0x08)) { $healthy = $false }

    $script:Checks | Format-Table -AutoSize
    $failed = @($script:Checks | Where-Object { $_.Result -eq 'FAIL' }).Count
    if ($failed -eq 0) {
        Write-Host "SELFTEST PASSED, $($script:Checks.Count) checks" -ForegroundColor Green
        return $true
    }
    Write-Host "SELFTEST FAILED, $failed of $($script:Checks.Count) checks" -ForegroundColor Red
    Write-Host 'See docs/bringup.md stage 4 and 5 for what each failure means.'
    return $false
}

if ($Action -eq 'list') {
    [void](Show-Ports)
    exit 0
}

$serial = $null
try {
    $register = $null
    $dataByte = $null
    if ($Address) { $register = Convert-ToByte -Text $Address -What 'Address' }
    if ($Value) { $dataByte = Convert-ToByte -Text $Value -What 'Value' }

    if ($Action -in @('read', 'write', 'dump') -and $null -eq $register) {
        throw "-Action $Action needs -Address, for example -Address 0x00"
    }
    if ($Action -eq 'write' -and $null -eq $dataByte) {
        throw '-Action write needs -Value, for example -Value 0xA5'
    }

    $serial = Open-Bridge -Name $Port -BaudRate $Baud
    Write-Host "port $Port open at $Baud 8N1"

    switch ($Action) {
        'whoami' {
            $reply = Read-Register -Serial $serial -Register 0x00
            $verdict = 'FAIL'
            if ($reply -eq 0x5A) { $verdict = 'PASS' }
            Write-Host ('WHO_AM_I replied 0x{0:X2}, expected 0x5A, {1}' -f $reply, $verdict)
            if ($reply -ne 0x5A) { exit 1 }
        }
        'read' {
            $reply = Read-Register -Serial $serial -Register $register
            Write-Host ('0x{0:X2} = 0x{1:X2}  ({0} decimal, {1} decimal)' -f $register, $reply)
        }
        'write' {
            Write-Register -Serial $serial -Register $register -Data $dataByte
            $reply = Read-Register -Serial $serial -Register $register
            $verdict = 'MISMATCH'
            if ($reply -eq $dataByte) { $verdict = 'read back matches' }
            Write-Host ('wrote 0x{0:X2} to 0x{1:X2}, read 0x{2:X2}, {3}' -f $dataByte, $register, $reply, $verdict)
            if ($reply -ne $dataByte) { exit 1 }
        }
        'dump' {
            $names = @{ 0x00 = 'WHO_AM_I'; 0x01 = 'CONFIG'; 0x02 = 'STATUS'; 0x03 = 'DATA' }
            $rows = @()
            foreach ($addr in 0x00..0x03) {
                $reply = Read-Register -Serial $serial -Register ([byte]$addr)
                $rows += [pscustomobject]@{
                    Address = ('0x{0:X2}' -f $addr)
                    Name    = $names[$addr]
                    Value   = ('0x{0:X2}' -f $reply)
                }
            }
            $rows | Format-Table -AutoSize
        }
        'selftest' {
            $ok = Invoke-SelfTest -Serial $serial
            if (-not $ok) { exit 1 }
        }
    }
}
catch {
    # One line, no PowerShell stack trace, and a non zero exit code so this can be
    # called from a script or CI and fail visibly.
    Write-Host ('error: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
finally {
    if ($serial -and $serial.IsOpen) {
        $serial.Close()
        $serial.Dispose()
    }
}

exit 0
