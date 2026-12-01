# Makes the spoken test clips in tools/clips with Windows' built-in
# text-to-speech (16 kHz mono, what the voice service expects).
#   powershell -File tools/make_speech_clips.ps1
Add-Type -AssemblyName System.Speech
$dir = Join-Path $PSScriptRoot "clips"
New-Item -ItemType Directory -Force $dir | Out-Null
$phrases = [ordered]@{
    "bzm1" = "slash B Z M route log"
    "bzm2" = "slash bzm route log"
    "chatter" = "slash chatter test"
    "questie" = "slash questie"
    "reload" = "slash reload"
    "rxp" = "slash R X P"
    "tomtom" = "slash way 45 30"
}
foreach ($name in $phrases.Keys) {
    $voice = New-Object System.Speech.Synthesis.SpeechSynthesizer
    $format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000,
        [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
        [System.Speech.AudioFormat.AudioChannel]::Mono)
    $voice.SetOutputToWaveFile((Join-Path $dir "$name.wav"), $format)
    $voice.Speak($phrases[$name])
    $voice.Dispose()
}
Get-ChildItem $dir | Select-Object Name, Length
