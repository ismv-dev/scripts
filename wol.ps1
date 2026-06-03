function wol($mac) {
    # 1. Convertir la MAC a un array de bytes
    $macBytes = $mac -split '[:-]' | ForEach-Object { [Convert]::ToByte($_, 16) }
    
    # 2. Crear el paquete: 6 bytes de 0xFF + (la MAC repetida 16 veces)
    $bytes = [byte[]](,0xFF * 6)
    for ($i = 0; $i -lt 16; $i++) {
        $bytes += $macBytes
    }
    
    # 3. Enviar mediante UDP
    $udp = [System.Net.Sockets.UdpClient]::new()
    $udp.Connect("192.168.100.255", 7)
    $udp.Send($bytes, $bytes.Length) | Out-Null
    $udp.Close()
    
    Write-Host "Magic Packet enviado a $mac"
}

wol("<mac>")