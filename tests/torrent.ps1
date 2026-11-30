# Torrent mode without a network: tests\fake_torrserver.py stands in for TorrServer and serves the e2e test
# videos as a two-episode torrent. A is the host, B a guest without the episodes, C a guest with its own copy
# of episode 1, D a guest of a raw host that sends bad torrent messages.
# Usage: powershell -ExecutionPolicy Bypass -File tests\torrent.ps1 -Mpv C:\path\mpv.exe [-Python python]
# Needs the test videos that e2e.ps1 creates in %TEMP%.
param([string]$Mpv = 'mpv', [string]$Python = 'python', [int]$Port = 47870, [int]$SharePort = 47871,
      [int]$EnginePort = 47872, [int]$RawPort = 47873, [int]$BtPort = 47874)
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot) 'watch-together'
$ep1 = Join-Path $env:TEMP 'watch-together-ep1.mkv'; $ep2 = Join-Path $env:TEMP 'watch-together-ep2.mkv'
$run = Join-Path $env:TEMP ('wt-torrent-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$cDir = Join-Path $run 'c-episodes'
New-Item -ItemType Directory -Force $run, $cDir | Out-Null
Copy-Item $ep1 (Join-Path $cDir 'S01E01.mkv')   # C's own copy of the torrent's first episode
$cover = Join-Path $run 'cover.jpg'; [IO.File]::WriteAllBytes($cover, (New-Object byte[] 1000))
$utf8 = New-Object System.Text.UTF8Encoding($false)
# The panel's marks; this file stays ASCII (PowerShell 5.1 reads BOM-less scripts as ANSI).
$yes = [string][char]0x2713; $no = [string][char]0x2717; $dash = [string][char]0x2014

$h1 = '1111111111111111111111111111111111111111'   # a magnet
$h2 = '2222222222222222222222222222222222222222'   # a .torrent file
$tfile = Join-Path $run 'show two.torrent'; [IO.File]::WriteAllText($tfile, $h2)
$speedFile = Join-Path $run 'speed.txt'; [IO.File]::WriteAllText($speedFile, '50000000')
# A release with its voice-over and ASS subtitles in folders of their own, and a font for the subtitles.
# The episodes stand in for audio files: audio-add takes their audio track.
$h4 = '4444444444444444444444444444444444444444'
$h6 = '6666666666666666666666666666666666666666'   # seasons in folders
$h7 = '7777777777777777777777777777777777777777'   # multiple dubs across episodes
$ass = Join-Path $run 'sub.ass'
[IO.File]::WriteAllText($ass, "[Script Info]`nScriptType: v4.00+`n`n[Events]`nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text`nDialogue: 0,0:00:01.00,0:00:50.00,Default,,0,0,0,,hello`n")
$cfg = @{ torrents = @{ $h1 = @(@('Show/S01E01.mkv', $ep1), @('Show/S01E02.mkv', $ep2), @('Show/cover.jpg', $cover));
                        $h2 = @(@('Two/T01.mkv', $ep2), @('Two/T02.mkv', $ep1));
                        $h4 = @(@('Ext/Show 01.mkv', $ep1), @('Ext/Show 02.mkv', $ep2),
                                @('Ext/Rus Sound/Anidub/Show 01.mka', $ep2), @('Ext/Rus Sound/Anidub/Show 02.mka', $ep1),
                                @('Ext/Rus Subs/Show 01.ass', $ass), @('Ext/Rus Subs/Show 02.ass', $ass),
                                @('Ext/Rus Subs/Fonts/Some Font.ttf', $cover));
                        $h6 = @(@('Big/Season 1/E01.mkv', $ep1), @('Big/Season 1/E02.mkv', $ep2), @('Big/Season 2/S2E01.mkv', $ep1));
                        $h7 = @(@('Dub/Ep 01.mkv', $ep1), @('Dub/Ep 02.mkv', $ep2), @('Dub/Ep 03.mkv', $ep1), @('Dub/Ep 04.mkv', $ep2),
                                @('Dub/Rus Sound/Anidub/Ep 01.mka', $ep2), @('Dub/Rus Sound/Anidub/Ep 02.mka', $ep1),
                                @('Dub/Rus Sound/Anidub/Ep 03.mka', $ep2), @('Dub/Rus Sound/Anidub/Ep 04.mka', $ep1),
                                @('Dub/Rus Sound/LostFilm/Ep 01.mka', $ep2), @('Dub/Rus Sound/LostFilm/Ep 02 - Sequel.mka', $ep1),
                                @('Dub/Rus Sound/LostFilm/Ep 04.mka', $ep1)) };
          speed_file = $speedFile; bt_port = $BtPort }
$cfgFile = Join-Path $run 'fake.json'; [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json -Depth 6 $cfg))
$magnet = "magnet:?xt=urn:btih:$h1&dn=Show&tr=udp%3A%2F%2Ftracker.example%3A80"

$failures = 0
function Check([string]$name, [bool]$ok, [string]$detail) {
    $mark = if ($ok) { 'PASS' } else { 'FAIL'; $script:failures++ }
    Write-Host ("[{0}] {1} {2}" -f $mark, $name, $detail)
}
function Open-Ipc([string]$pipe) {
    $s = New-Object System.IO.Pipes.NamedPipeClientStream('.', $pipe, [System.IO.Pipes.PipeDirection]::InOut)
    for ($i = 0; $i -lt 50; $i++) { try { $s.Connect(200); break } catch { } }
    $w = New-Object System.IO.StreamWriter($s, $utf8); $w.AutoFlush = $true
    @{ r = (New-Object System.IO.StreamReader($s, $utf8)); w = $w; id = 0 }
}
function I($ipc, [object[]]$cmd) {
    $ipc.id++
    $ipc.w.WriteLine((ConvertTo-Json -Compress -InputObject @{ command = $cmd; request_id = $ipc.id }))
    while ($true) { $m = ConvertFrom-Json $ipc.r.ReadLine(); if ($m.request_id -eq $ipc.id) { return $m.data } }
}
function P($ipc, [string]$prop) { I $ipc @('get_property', $prop) }
function Wait-Until([scriptblock]$cond, [double]$s = 5) {
    $e = [DateTime]::Now.AddSeconds($s)
    while ([DateTime]::Now -lt $e) { if (& $cond) { return $true }; Start-Sleep -Milliseconds 200 }
    & $cond
}
function Start-Player([string]$n, [string[]]$files, [int]$port = $Port, [string]$lang = 'en') {
    $dir = Join-Path $run "cfg-$n"
    New-Item -ItemType Directory -Force $dir | Out-Null
    $opts = "watch_together-port=$port,watch_together-share_port=$SharePort,watch_together-auto_update=no," +
            "watch_together-lang=$lang,watch_together-name=$n,watch_together-torrent_check=4," +
            "watch_together-torrent_url=http://127.0.0.1:$EnginePort"
    Start-Process $Mpv -PassThru -WindowStyle Hidden -ArgumentList (@("--config-dir=`"$dir`"", '--vo=null', '--ao=null', '--idle=yes',
        "--script=$script", "--script-opts=$opts", "--input-ipc-server=wt-tor-$n") + ($files | ForEach-Object { "`"$_`"" }))
}
function Title($ipc) { [string](P $ipc 'media-title') }
function Engine-Count($ipc) { @((P $ipc 'playlist') | Where-Object { $_.filename -like "http://127.0.0.1:$EnginePort/stream/*" }).Count }
function Panel($ipc) { @(P $ipc 'user-data/watch-together/panel') -join ' | ' }
function Engine-Log { @((Invoke-RestMethod -UseBasicParsing "http://127.0.0.1:$EnginePort/log") | ForEach-Object { $_ }) }  # one item per entry
# Room peers add a tracker of their own and the host's helper readers ask with a Range; Added leaves both out.
function Peer-Adds { @(Engine-Log | Where-Object { $_ -like '*&tr=http%3A%2F%2F127.0.0.1%3A*' }) }
function Added { @(Engine-Log | Where-Object { $_ -notlike 'range *' -and $_ -notlike '*&tr=http%3A%2F%2F127.0.0.1%3A*' }) }
function Read-Bytes($stream, [int]$n) {
    $stream.ReadTimeout = 5000; $buf = New-Object byte[] $n; $got = 0
    try { while ($got -lt $n) { $r = $stream.Read($buf, $got, $n - $got); if ($r -le 0) { break }; $got += $r } } catch { }
    $utf8.GetString($buf, 0, $got)
}
function Spread($list) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = foreach ($x in $list) {
        $pos = P $x 'time-pos'
        if (-not (P $x 'pause')) { $pos -= $sw.Elapsed.TotalSeconds }
        $pos
    }
    ($p | Measure-Object -Maximum).Maximum - ($p | Measure-Object -Minimum).Minimum
}

$fake = Start-Process $Python -PassThru -WindowStyle Hidden -ArgumentList @('-I', "`"$(Join-Path $PSScriptRoot 'fake_torrserver.py')`"", "$EnginePort", "`"$cfgFile`"")
$procs = @()
$listener = $null
$bt = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $BtPort)   # A's engine's BitTorrent port
$bt.Start()
try {
    [void](Wait-Until { try { [void](Invoke-WebRequest -UseBasicParsing "http://127.0.0.1:$EnginePort/echo"); $true } catch { $false } } 10)
    $procs += Start-Player 'A' @($ep1)
    $procs += Start-Player 'B' @($ep1)
    $procs += Start-Player 'C' @((Join-Path $cDir 'S01E01.mkv'))
    $a = Open-Ipc 'wt-tor-A'; $b = Open-Ipc 'wt-tor-B'; $c = Open-Ipc 'wt-tor-C'
    [void](Wait-Until { (P $a 'time-pos') -gt 0 -and (P $b 'time-pos') -gt 0 -and (P $c 'time-pos') -gt 0 } 10)

    # Alone: a magnet turns into the torrent's videos, the chooser picks episode 2, which opens paused.
    $null = I $a @('loadfile', $magnet, 'replace')
    $ok = Wait-Until { (Engine-Count $a) -eq 2 } 10
    Start-Sleep -Milliseconds 300  # the chooser opens right after the files are in
    $null = I $a @('script-message', 'watch-together-pick', '2')
    $ok = $ok -and (Wait-Until { (Title $a) -eq 'S01E02.mkv' -and (P $a 'duration') -gt 0 } 10)
    $pl = @((P $a 'playlist') | ForEach-Object { $_.filename })
    Check 'magnet becomes the video files, the chosen one plays' ($ok -and $pl.Count -eq 2 -and -not ($pl -like 'magnet:*')) ($pl -join ', ')
    Check 'picked episode opens paused for the swarm check' ((P $a 'pause') -eq $true) ''
    Check 'the magnet reached the engine unchanged' ((Added) -contains $magnet) ((Added) -join ', ')
    $ok = Wait-Until { (Panel $a) -match "$yes A" } 10
    Check 'alone: the check shows a fast swarm as enough' $ok (Panel $a)

    # The stream buffer: chosen in the menu, cut while free RAM runs low, back once memory is free again.
    # (torrent.ps1 also reports the real free RAM every 5 s, so the fake reports repeat until they show.)
    $null = I $a @('script-message', 'watch-together-buffer', '2048')
    $ok = Wait-Until { (P $a 'demuxer-max-bytes') -eq 1536MB -and (P $a 'demuxer-max-back-bytes') -eq 512MB } 3
    Check 'the buffer choice reaches the playing stream' $ok ("ahead={0} behind={1}" -f (P $a 'demuxer-max-bytes'), (P $a 'demuxer-max-back-bytes'))
    Check 'the watched part keeps to its own limit' ((P $a 'demuxer-donate-buffer') -eq $false) ''
    # A little short (about 1.8 GB allowed of 2 GB): 3/4 of the cut comes off the watched part, 1/4 off the
    # far end of the part ahead, so some of what was watched stays for a short rewind.
    $ok = Wait-Until { $null = I $a @('script-message-to', 'watch_together', 'watch-together-ram', '3000', '8000')
                       $fromBack = 512MB - (P $a 'demuxer-max-back-bytes'); $fromAhead = 1536MB - (P $a 'demuxer-max-bytes')
                       $fromAhead -gt 0 -and [math]::Abs($fromBack - 3 * $fromAhead) -le 2MB } 5
    Check 'a little short of RAM: 3/4 of the cut from the watched part, 1/4 from ahead' $ok ("ahead={0} behind={1}" -f ((P $a 'demuxer-max-bytes') / 1MB), ((P $a 'demuxer-max-back-bytes') / 1MB))
    $ok = Wait-Until { $null = I $a @('script-message-to', 'watch_together', 'watch-together-ram', '500', '8000'); (P $a 'demuxer-max-bytes') -eq 96MB -and (P $a 'demuxer-max-back-bytes') -eq 32MB } 5
    Check 'low free RAM cuts the buffer' $ok ("ahead={0} behind={1}" -f (P $a 'demuxer-max-bytes'), (P $a 'demuxer-max-back-bytes'))
    $ok = Wait-Until { $null = I $a @('script-message-to', 'watch_together', 'watch-together-ram', '30000', '32000'); (P $a 'demuxer-max-bytes') -eq 1536MB } 5
    Check 'free RAM again restores it' $ok ("ahead={0}" -f (P $a 'demuxer-max-bytes'))

    # Room: B (nothing of the torrent) and C (own episode 1) join and follow onto episode 2.
    $null = I $a @('script-message', 'watch-together-host'); Start-Sleep -Milliseconds 800
    $null = I $b @('script-message', 'watch-together-join'); $null = I $c @('script-message', 'watch-together-join')
    $ok = Wait-Until { (Title $b) -eq 'S01E02.mkv' -and (Title $c) -eq 'S01E02.mkv' } 15
    Check 'guests follow the host onto a torrent episode' $ok ("b={0} c={1}" -f (Title $b), (Title $c))
    Check 'guests add the magnet with its trackers' (@((Added) | Where-Object { $_ -eq $magnet }).Count -ge 3) ((Added) -join ', ')
    $cl = @((P $c 'playlist') | ForEach-Object { $_.filename })
    Check "C keeps its own episode 1 and streams only episode 2" ((Engine-Count $c) -eq 1 -and ($cl -like '*S01E01.mkv').Count -eq 1) ($cl -join ', ')

    # Room peers: each guest's engine gets a tracker of its torrent.ps1 on 127.0.0.1, which names the guest's
    # tunnel for the room torrent only; the tunnel goes through A's share port to A's engine's BitTorrent port.
    $ok = Wait-Until { (Peer-Adds).Count -ge 2 } 10
    $tr = if ($ok) { [Uri]::UnescapeDataString([regex]::Match((Peer-Adds)[0], 'tr=([^&]+)').Groups[1].Value) } else { '' }
    $wc = New-Object Net.WebClient
    $ann = [byte[]]@(); $none = ''
    try {
        $ann = $wc.DownloadData($tr + '?info_hash=' + (-join (0..19 | ForEach-Object { '%' + $h1.Substring($_ * 2, 2) })) + '&compact=1')
        $none = [Text.Encoding]::ASCII.GetString($wc.DownloadData($tr + '?info_hash=' + ('%22' * 20) + '&compact=1'))
    } catch { }
    $at = [Text.Encoding]::ASCII.GetString($ann).IndexOf('5:peers6:')
    Check "a guest's engine learns its tunnel for the room torrent, nothing for another" ($ok -and $at -ge 0 -and $none -match '5:peers0:') ((Peer-Adds) -join ', ')
    $reply = ''; $got = ''
    if ($at -ge 0) {
        $tun = New-Object System.Net.Sockets.TcpClient('127.0.0.1', ($ann[$at + 13] * 256 + $ann[$at + 14]))
        $ts = $tun.GetStream(); $x = $utf8.GetBytes('bt-hello'); $ts.Write($x, 0, 8)
        $acc = $bt.AcceptTcpClientAsync()
        if ($acc.Wait(10000)) {
            $hs = $acc.Result.GetStream(); $got = Read-Bytes $hs 8
            $x = $utf8.GetBytes('bt-reply'); $hs.Write($x, 0, 8)
            $reply = Read-Bytes $ts 8
            $acc.Result.Close()
        }
        $tun.Close()
    }
    $alog = Get-Content -Raw -Encoding UTF8 (Join-Path $run 'cfg-A\watch_together_torrent.log') -ErrorAction SilentlyContinue
    Check "the tunnel reaches the host's engine through its share port, both ways" ($got -eq 'bt-hello' -and $reply -eq 'bt-reply' -and $alog -match 'room peers: \w+''s torrent engine is linked') ("host got '{0}', guest got '{1}'" -f $got, $reply)

    # The swarm check: everyone measures; a slow swarm is flagged; play ends the check for all.
    $null = I $a @('script-message', 'watch-together-check')
    $ok = Wait-Until { $p = Panel $a; $p -match "$yes A" -and $p -match "$yes B" -and $p -match "$yes C" } 15
    Check 'room check: everyone fast enough' $ok (Panel $a)
    Check 'guests see the check too' ((Panel $b) -match 'Checking the swarm|Swarm check') (Panel $b)
    $blog = Get-Content -Raw -Encoding UTF8 (Join-Path $run 'cfg-B\watch_together_torrent.log') -ErrorAction SilentlyContinue
    Check "a guest's torrent log tells the story" ($blog -match 'room torrent: 1{40}' -and $blog -match 'episodes known' -and $blog -match 'check start: hash 1{40}') ''
    [IO.File]::WriteAllText($speedFile, '1000')
    $null = I $a @('script-message', 'watch-together-check')
    $ok = Wait-Until { $p = Panel $a; $p -match "$no A" -and $p -match "$no B" } 15
    Check 'room check: a slow swarm is flagged' $ok (Panel $a)
    [IO.File]::WriteAllText($speedFile, '50000000')
    $null = I $b @('set_property', 'pause', $false)   # a guest's play starts the room and ends the check
    $ok = Wait-Until { -not (P $a 'pause') -and -not (P $c 'pause') -and (Panel $a) -notmatch 'swarm' -and (Panel $b) -notmatch 'swarm' } 10
    Check 'play ends the check for everyone' $ok ("a={0} | b={1}" -f (Panel $a), (Panel $b))
    Start-Sleep 2
    $s = Spread @($a, $b, $c)
    Check 'torrent episode plays in sync' ($s -lt 0.3) ("spread={0:N3}s" -f $s)

    # Episode change: C goes to its own file, B streams.
    $null = I $a @('playlist-prev')
    $ok = Wait-Until { (Title $b) -eq 'S01E01.mkv' -and (Title $c) -eq 'S01E01.mkv' } 10
    Check 'host episode change: C plays its own copy, B the stream' ($ok -and (P $c 'path') -notlike 'http*' -and (P $b 'path') -like 'http*') ("c={0}" -f (P $c 'path'))
    Start-Sleep 1
    $null = I $b @('seek', 120, 'absolute')
    $ok = Wait-Until { [math]::Abs((P $a 'time-pos') - 120) -lt 3 -and [math]::Abs((P $c 'time-pos') - 120) -lt 3 } 10
    Start-Sleep 1.5
    Check 'guest seek on a torrent episode reaches everyone' ($ok -and (Spread @($a, $b, $c)) -lt 0.3) ''
    $null = I $a @('script-message', 'watch-together-check')   # pauses the room on episode 1
    $ok = Wait-Until { (Panel $a) -match "$yes C $dash own file" } 10
    Check 'room check: a guest with its own copy needs no swarm' $ok (Panel $a)
    $null = I $a @('set_property', 'pause', $false)

    # Near the end of a torrent episode (70 s left of 600), A and B, who stream it, have their engines fetch the
    # start of episode 2 ahead; C plays its own copy of episode 1 and asks for nothing.
    $null = I $a @('seek', 530, 'absolute')
    $ok = Wait-Until { @((Added) | Where-Object { $_ -eq "preload $h1 2" }).Count -eq 2 } 10
    Start-Sleep 2   # no third one comes
    $pre = @((Added) | Where-Object { $_ -like 'preload*' })
    Check 'near the end, the next episode is fetched ahead' ($ok -and $pre.Count -eq 2) ($pre -join ', ')

    # A .torrent file: guests get it from the host's share port and add it as a file. Its streams stall
    # after 150 KB (a slow swarm): a guest that is short of video says where, and the host's engine gets a
    # reader there, so that part comes to the host's engine and on to the guest's over the room peer link.
    $cfg.stall = @{ $h2 = 150000 }; [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json -Depth 6 $cfg))
    $null = I $a @('loadfile', $tfile, 'replace')
    [void](Wait-Until { (Engine-Count $a) -eq 2 } 10)
    Start-Sleep -Milliseconds 300
    $null = I $a @('script-message', 'watch-together-pick', '1')
    $ok = Wait-Until { (Title $b) -eq 'T01.mkv' -and (Title $c) -eq 'T01.mkv' } 20
    $fileAdds = @((Added) | Where-Object { $_ -like "file:///*/watch-together/$h2-*.torrent" })
    Check 'a .torrent reaches the guests through the share port' ($ok -and $fileAdds.Count -ge 2) ((Added) -join ', ')
    Check "the room's old torrent leaves the guests' playlists" (-not (@((P $b 'playlist') | Where-Object { $_.filename -like "*$h1*" }))) ''
    $ok = Wait-Until { @(Engine-Log | Where-Object { $_ -match "^range $h2 1 \d+$" }).Count -ge 1 } 15
    Check "a stuck guest gets a reader in the host's engine where it stands" $ok (@(Engine-Log | Where-Object { $_ -like 'range *' }) -join ', ')
    $cfg.Remove('stall'); [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json -Depth 6 $cfg))
    $null = I $a @('set_property', 'pause', $false)

    # Resume memory per torrent: back to the magnet, from the clipboard this time. A torrent watched before
    # asks nothing: it goes on with the episode and time it stopped at (an open chooser would hold it).
    # The user's clipboard is put back afterwards.
    $saved = P $a 'clipboard/text'
    $null = I $a @('set_property', 'clipboard/text', $magnet)
    $null = I $a @('script-message', 'watch-together-open-torrent')
    $ok = Wait-Until { (Title $a) -eq 'S01E01.mkv' -and (P $a 'time-pos') -gt 100 -and (Engine-Count $a) -eq 2 } 10
    if ($null -ne $saved) { $null = I $a @('set_property', 'clipboard/text', $saved) }
    $pl = @((P $a 'playlist') | ForEach-Object { $_.filename })
    Check 'from the clipboard, a torrent watched before goes on where it stopped, no chooser' $ok ("{0} at {1}; {2}" -f (Title $a), (P $a 'time-pos'), ($pl -join ', '))
    $null = I $a @('set_property', 'pause', $false)

    # Back to a local file: the room is no torrent room any more.
    $null = I $a @('loadfile', $ep1, 'replace')
    $ok = Wait-Until { (Engine-Count $b) -eq 0 } 10
    Check 'host back on a local file: guests drop the torrent episodes' $ok ("b streams: {0}" -f (Engine-Count $b))

    # Extra tracks: E (Russian display language) opens a release whose voice-over and ASS subtitles lie in
    # folders of their own. Each episode gets its own files as tracks, the Russian voice-over plays, and the
    # subtitles' font is fetched and used from the next episode on.
    $peProc = Start-Player 'E' @($ep1) $Port 'ru'
    $procs += $peProc
    $pe = Open-Ipc 'wt-tor-E'
    [void](Wait-Until { (P $pe 'time-pos') -gt 0 } 10)
    $fontDir = Join-Path $env:TEMP "watch-together\fonts\$h4"
    Remove-Item -Recurse -Force $fontDir -ErrorAction SilentlyContinue
    $null = I $pe @('loadfile', "magnet:?xt=urn:btih:$h4", 'replace')
    [void](Wait-Until { (Engine-Count $pe) -eq 2 } 10)
    Start-Sleep -Milliseconds 300
    $null = I $pe @('script-message', 'watch-together-pick', '1')
    # (The stand-in audio files are episodes, so audio-add brings their video along; only audio and subtitles count.)
    function Ext-Tracks($ipc) { @((P $ipc 'track-list') | Where-Object { $_.external -and $_.type -ne 'video' }) }
    function Show-Tracks($ipc) { (Ext-Tracks $ipc | ForEach-Object { "{0} '{1}' {2} sel={3} {4}" -f $_.type, $_.title, $_.lang, $_.selected, $_.'external-filename' }) -join ' | ' }
    $ok = Wait-Until { (Title $pe) -eq 'Show 01.mkv' -and (Ext-Tracks $pe).Count -eq 2 } 15
    $audio = Ext-Tracks $pe | Where-Object { $_.type -eq 'audio' }
    $sub = Ext-Tracks $pe | Where-Object { $_.type -eq 'sub' }
    Check 'an episode gets its voice-over and subtitles from the torrent' ($ok -and $audio.title -eq 'Anidub' -and $audio.lang -eq 'ru' -and
        $audio.'external-filename' -like "*link=$h4&index=3&*" -and $sub.title -eq 'Rus Subs' -and $sub.'external-filename' -like '*index=5&*') (Show-Tracks $pe)
    Check 'a Russian player hears the Russian voice-over first' ($audio.selected -eq $true) (Show-Tracks $pe)
    $ok = Wait-Until { Test-Path (Join-Path $fontDir '7.ttf') } 10
    Check "the subtitles' font is fetched" $ok $fontDir
    $null = I $pe @('playlist-next')
    $ok = Wait-Until { (Title $pe) -eq 'Show 02.mkv' -and @(Ext-Tracks $pe | Where-Object { $_.'external-filename' -like '*index=4&*' -or $_.'external-filename' -like '*index=6&*' }).Count -eq 2 } 15
    Check 'the next episode gets its own tracks' $ok (Show-Tracks $pe)
    Check 'the font folder applies from the next episode' ((P $pe 'sub-fonts-dir') -eq $fontDir) (P $pe 'sub-fonts-dir')

    # Audio track memory across episodes (and across restart): pick a second dub on ep 1, keep it on ep 2
    # (even when the file's own title differs), fall back on ep 3 without forgetting it for ep 4, keep an
    # untitled original track when switched to it, and keep the choice after restarting mpv.
    function Sel-Audio($ipc) { @((P $ipc 'track-list') | Where-Object { $_.type -eq 'audio' -and $_.selected })[0] }
    $null = I $pe @('loadfile', "magnet:?xt=urn:btih:$h7", 'replace')
    [void](Wait-Until { (Engine-Count $pe) -eq 4 } 10)
    Start-Sleep -Milliseconds 300
    $null = I $pe @('script-message', 'watch-together-pick', '1')
    $ok = Wait-Until { (Title $pe) -eq 'Ep 01.mkv' -and @(Ext-Tracks $pe | Where-Object { $_.type -eq 'audio' }).Count -eq 2 } 15
    $lf = Ext-Tracks $pe | Where-Object { $_.type -eq 'audio' -and $_.title -eq 'LostFilm' }
    if ($ok -and $lf) { $null = I $pe @('set_property', 'aid', [string]$lf.id) }
    $ok = $ok -and (Wait-Until { (Sel-Audio $pe).title -eq 'LostFilm' } 5)
    $null = I $pe @('playlist-next')
    $ok2 = $ok -and (Wait-Until { (Title $pe) -eq 'Ep 02.mkv' -and (Sel-Audio $pe).'external-filename' -like '*index=10&*' } 15)
    Check 'chosen dub stays on the next episode (by folder even when title has episode name)' $ok2 (Show-Tracks $pe)
    $null = I $pe @('playlist-next')
    $ok3 = $ok2 -and (Wait-Until { (Title $pe) -eq 'Ep 03.mkv' -and (Sel-Audio $pe).title -eq 'Anidub' } 15)
    Check 'episode missing the chosen dub falls back without overwriting the preference' $ok3 (Show-Tracks $pe)
    $null = I $pe @('playlist-next')
    $ok4 = $ok3 -and (Wait-Until { (Title $pe) -eq 'Ep 04.mkv' -and (Sel-Audio $pe).title -eq 'LostFilm' } 15)
    Check 'later episode restores the chosen dub after fallback' $ok4 (Show-Tracks $pe)
    $null = I $pe @('set_property', 'aid', '1')
    [void](Wait-Until { (Sel-Audio $pe).id -eq 1 } 5)
    $null = I $pe @('playlist-prev')
    $ok5 = $ok4 -and (Wait-Until { (Title $pe) -eq 'Ep 03.mkv' -and (Sel-Audio $pe).id -eq 1 -and -not (Sel-Audio $pe).external } 15)
    Check 'switching to untitled embedded track is preserved on episode switch' $ok5 (Show-Tracks $pe)
    # Switch back to LostFilm on Ep 04, quit E, and reopen in a new mpv with E's config folder.
    $null = I $pe @('playlist-next')
    [void](Wait-Until { (Title $pe) -eq 'Ep 04.mkv' -and @(Ext-Tracks $pe | Where-Object { $_.type -eq 'audio' }).Count -eq 2 } 15)
    $lf4 = Ext-Tracks $pe | Where-Object { $_.type -eq 'audio' -and $_.title -eq 'LostFilm' }
    if ($lf4) { $null = I $pe @('set_property', 'aid', [string]$lf4.id) }
    [void](Wait-Until { (Sel-Audio $pe).title -eq 'LostFilm' } 5)
    $null = I $pe @('quit')
    [void](Wait-Until { $peProc.HasExited } 10)
    $procs += Start-Player 'E' @($ep1) $Port 'ru'
    $pe2 = Open-Ipc 'wt-tor-E'
    [void](Wait-Until { (P $pe2 'time-pos') -gt 0 } 10)
    $null = I $pe2 @('loadfile', "magnet:?xt=urn:btih:$h7", 'replace')
    $ok6 = Wait-Until { (Title $pe2) -eq 'Ep 04.mkv' -and (Sel-Audio $pe2).title -eq 'LostFilm' } 15
    Check 'chosen dub is remembered in history across mpv restarts' $ok6 (Show-Tracks $pe2)
    # Non-Russian UI: choosing a dub with cycle audio still carries over to the next episode.
    $procs += Start-Player 'H' @($ep1) $Port 'en'
    $ph = Open-Ipc 'wt-tor-H'
    [void](Wait-Until { (P $ph 'time-pos') -gt 0 } 10)
    $null = I $ph @('loadfile', "magnet:?xt=urn:btih:$h7", 'replace')
    [void](Wait-Until { (Engine-Count $ph) -eq 4 } 10)
    Start-Sleep -Milliseconds 300
    $null = I $ph @('script-message', 'watch-together-pick', '1')
    [void](Wait-Until { (Title $ph) -eq 'Ep 01.mkv' -and @(Ext-Tracks $ph | Where-Object { $_.type -eq 'audio' }).Count -eq 2 } 15)
    $lfh = Ext-Tracks $ph | Where-Object { $_.type -eq 'audio' -and $_.title -eq 'LostFilm' }
    if ($lfh) { $null = I $ph @('set_property', 'aid', [string]$lfh.id) }
    [void](Wait-Until { (Sel-Audio $ph).title -eq 'LostFilm' } 5)
    $null = I $ph @('playlist-next')
    $ok7 = Wait-Until { (Title $ph) -eq 'Ep 02.mkv' -and (Sel-Audio $ph).'external-filename' -like '*index=10&*' } 15
    Check 'non-Russian UI keeps manually chosen dub across episodes' $ok7 (Show-Tracks $ph)

    # The window's close button while a dropped torrent waits for its episode to be chosen: mpv waits for the
    # plugin's held load, so the plugin must let go, and mpv quits.
    $pf = Start-Player 'F' @($ep1)
    $pff = Open-Ipc 'wt-tor-F'
    [void](Wait-Until { (P $pff 'time-pos') -gt 0 } 10)
    $null = I $pff @('loadfile', $magnet, 'replace')
    [void](Wait-Until { (Engine-Count $pff) -eq 2 } 10)
    Start-Sleep -Milliseconds 500   # the chooser is open now
    try { $null = I $pff @('keypress', 'CLOSE_WIN') } catch { }
    $ok = Wait-Until { $pf.HasExited } 10
    Check 'the close button quits mpv while the episode chooser is open' $ok ''

    # Seasons in folders: the chooser lists the folders; Enter opens one, Back and Esc go back to the folder list
    # with the folder just left in focus. Season 2 -> Back -> Season 1 -> Esc -> Season 2 -> its episode.
    # (A flat list would pick E02 at the second key.)
    $procs += Start-Player 'G' @($ep1)
    $pg = Open-Ipc 'wt-tor-G'
    [void](Wait-Until { (P $pg 'time-pos') -gt 0 } 10)
    $null = I $pg @('loadfile', "magnet:?xt=urn:btih:$h6", 'replace')
    [void](Wait-Until { (Engine-Count $pg) -eq 3 } 10)
    foreach ($key in @('DOWN', 'ENTER', 'UP', 'ENTER', 'UP', 'ENTER', 'ESC', 'DOWN', 'ENTER', 'ENTER')) {
        Start-Sleep -Milliseconds 400
        $null = I $pg @('keypress', $key)
    }
    $ok = Wait-Until { (Title $pg) -eq 'S2E01.mkv' } 10
    Check 'folders in the chooser: in, Back, Esc, the folder left in focus, pick' $ok (Title $pg)

    # A raw host sends bad torrent messages; nothing but a clean magnet may reach D's engine.
    $listener = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $RawPort)
    $listener.Start()
    $procs += Start-Player 'D' @($ep1) $RawPort
    $d = Open-Ipc 'wt-tor-D'
    [void](Wait-Until { (P $d 'time-pos') -gt 0 } 10)
    $null = I $d @('script-message', 'watch-together-join')
    $peer = $listener.AcceptTcpClient(); $ps = $peer.GetStream()
    function Send-Raw($obj) { $x = $utf8.GetBytes((ConvertTo-Json -Compress -Depth 5 $obj) + "`n"); $ps.Write($x, 0, $x.Length) }
    $before = (Added).Count
    Send-Raw @{ t = 'welcome'; you = 'D' }
    Send-Raw @{ t = 'torrent'; hash = 'zz' + $h1.Substring(2) }
    Send-Raw @{ t = 'torrent'; hash = '../' + $h1.Substring(3) }
    Start-Sleep 1.5
    Check 'bad hashes never reach the engine' ((Added).Count -eq $before) ((Added) | Select-Object -Skip $before)
    Send-Raw @{ t = 'torrent'; hash = $h1.ToUpper(); magnet = "magnet:?xt=urn:btih:$h1`nquit" }
    $ok = Wait-Until { (Engine-Count $d) -eq 2 } 10
    $new = @((Added) | Select-Object -Skip $before)
    Check 'a magnet with a line break is replaced by a plain one' ($ok -and $new.Count -eq 1 -and $new[0] -eq "magnet:?xt=urn:btih:$h1") ($new -join ', ')

    # A room torrent the guest's engine cannot take (here unknown to it, as with no file list from the swarm)
    # is tried again 30 s later; the host sends it only once.
    $h3 = '3333333333333333333333333333333333333333'
    Send-Raw @{ t = 'torrent'; hash = $h3 }
    $dlog = Join-Path $run 'cfg-D\watch_together_torrent.log'
    $failedOnce = Wait-Until { (Get-Content -Raw -Encoding UTF8 $dlog) -match 'adding failed' } 10
    $cfg.torrents[$h3] = @(@('Three/E1.mkv', $ep1), @('Three/E2.mkv', $ep2))
    [IO.File]::WriteAllText($cfgFile, (ConvertTo-Json -Depth 6 $cfg))
    $ok = Wait-Until { @((P $d 'playlist') | Where-Object { $_.filename -like "*$h3*" }).Count -eq 2 } 45
    Check 'a room torrent that failed is tried again' ($failedOnce -and $ok -and (Get-Content -Raw -Encoding UTF8 $dlog) -match 'trying again') ''
    $peer.Close()
} finally {
    foreach ($p in $procs) { if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
    if ($listener) { $listener.Stop() }
    $bt.Stop()
    if (-not $fake.HasExited) { Stop-Process -Id $fake.Id -Force -ErrorAction SilentlyContinue }
    Get-CimInstance Win32_Process -Filter "Name='mpv.exe'" | Where-Object { $_.CommandLine -match 'wt-tor-' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Remove-Item -Recurse -Force $run -ErrorAction SilentlyContinue
}
if ($failures) { Write-Host "$failures check(s) failed"; exit 1 }
Write-Host 'all checks passed'
