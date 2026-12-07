# Builds sample PDFs for the editing spike with the PDF producers installed on this PC (Word, Edge).
#   powershell -File tool/edit_spike/make_samples.ps1 -Out <folder>
# Word is shown briefly and saves with SaveAs2: hidden ExportAsFixedFormat hung without any window on this PC.
# -NoWord skips it.
# Keep this file ASCII: Windows PowerShell 5.1 reads BOM-less scripts with the system code page.
param([Parameter(Mandatory)][string]$Out, [switch]$NoWord)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path

Add-Type -AssemblyName System.Drawing
$png = Join-Path $Out 'picture.png'
$bmp = New-Object System.Drawing.Bitmap 400, 240
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::SteelBlue)
$g.FillEllipse([System.Drawing.Brushes]::Gold, 120, 40, 160, 160)
$g.Dispose(); $bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()

# Korean sample text, written as code points to stay ASCII.
function Get-Text([int[]]$codes) { -join ($codes | ForEach-Object { [char]$_ }) }
$title = (Get-Text 0xBD84,0xAE30) + ' ' + (Get-Text 0xBCF4,0xACE0,0xC11C) + ' Quarterly Report'
$body = (Get-Text 0xC774,0xBC88) + ' ' + (Get-Text 0xBD84,0xAE30) + ' ' + (Get-Text 0xB9E4,0xCD9C,0xC740) +
  ' 1,234' + (Get-Text 0xC5B5,0xC6D0,0xC73C,0xB85C) + ' ' + (Get-Text 0xC99D,0xAC00,0xD588,0xC2B5,0xB2C8,0xB2E4) +
  '. Revenue grew by 12% compared with the previous quarter, driven by new customers.'

$html = Join-Path $Out 'page.html'
@"
<!doctype html><meta charset="utf-8">
<body style="font-family:'Malgun Gothic'">
<h1>$title</h1><p>$body</p>
<img src="picture.png" width="300">
<table border="1" cellspacing="0" cellpadding="6"><tr><th>Item</th><th>Value</th></tr><tr><td>Alpha</td><td>42</td></tr></table>
<p style="background:linear-gradient(90deg,#fdd,#ddf);opacity:.8">$body</p>
</body>
"@ | Set-Content -Encoding utf8 $html

if (-not $NoWord) { try {
  $word = New-Object -ComObject Word.Application
  $word.Visible = $true
  $word.DisplayAlerts = 0
  $doc = $word.Documents.Add()
  $sel = $word.Selection
  $sel.Font.Name = 'Malgun Gothic'
  $sel.Font.Size = 20; $sel.TypeText($title); $sel.TypeParagraph()
  $sel.Font.Size = 11; $sel.TypeText($body); $sel.TypeParagraph()
  [void]$sel.InlineShapes.AddPicture($png)
  $sel.EndKey(6) | Out-Null
  $sel.TypeParagraph()
  $sel.Font.Name = 'Times New Roman'
  $sel.TypeText('Plain English paragraph set in Times New Roman, AVATAR Wave To.')
  $doc.SaveAs2([string](Join-Path $Out 'word.pdf'), 17)
  $doc.Close($false)
  $word.Quit()
  'word.pdf ok'
} catch { "word.pdf failed: $_" } }

$edge = "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
if (Test-Path $edge) {
  $pdf = Join-Path $Out 'edge.pdf'
  $profileDir = Join-Path $Out 'edge-profile'
  Start-Process -Wait $edge -ArgumentList '--headless', '--disable-gpu', "--user-data-dir=`"$profileDir`"", '--no-pdf-header-footer', "--print-to-pdf=`"$pdf`"", "`"$(([Uri]$html).AbsoluteUri)`""
  "edge.pdf exists: $(Test-Path $pdf)"
}
