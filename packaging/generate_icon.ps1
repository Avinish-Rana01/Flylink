$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$folder=Join-Path $PSScriptRoot '..\studio\FlylinkStudio\Assets'
[IO.Directory]::CreateDirectory($folder) | Out-Null
$icons=foreach($n in 16,24,32,48,64,128,256) {
  $bitmap=[Drawing.Bitmap]::new($n,$n)
  $g=[Drawing.Graphics]::FromImage($bitmap)
  $g.SmoothingMode='AntiAlias'
  $g.ScaleTransform(($n/108.0),($n/108.0))
  $bg=[Drawing.Drawing2D.GraphicsPath]::new()
  $bg.AddArc(0,0,44,44,180,90)
  $bg.AddArc(64,0,44,44,270,90)
  $bg.AddArc(64,64,44,44,0,90)
  $bg.AddArc(0,64,44,44,90,90)
  $bg.CloseFigure()
  $brush=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#315EF6'))
  $g.FillPath($brush,$bg)
  $pen=[Drawing.Pen]::new([Drawing.Color]::White, $(if($n -le 24){7}else{5}))
  $pen.LineJoin='Round'
  $g.DrawPolygon($pen,[Drawing.Point[]]@([Drawing.Point]::new(27,49),[Drawing.Point]::new(81,27),[Drawing.Point]::new(61,81),[Drawing.Point]::new(51,57)))
  $g.DrawLine($pen,51,57,81,27)
  $m=[IO.MemoryStream]::new()
  $bitmap.Save($m,[Drawing.Imaging.ImageFormat]::Png)
  [pscustomobject]@{Size=$n;Bytes=$m.ToArray()}
  foreach($obj in $m,$bg,$pen,$brush,$g,$bitmap){$obj.Dispose()}
}
$writer=[IO.BinaryWriter]::new([IO.File]::Create((Join-Path $folder 'flylink.ico')))
try {
  foreach($n in 0,1,$icons.Count){$writer.Write([uint16]$n)}
  $offset=6+16*$icons.Count
  foreach($i in $icons){
    $writer.Write([byte]($i.Size%256))
    $writer.Write([byte]($i.Size%256))
    foreach($n in 0,1,32){$writer.Write([uint16]$n)}
    $writer.Write([int]$i.Bytes.Length)
    $writer.Write([int]$offset)
    $offset+=$i.Bytes.Length
  }
  foreach($i in $icons){$writer.Write([byte[]]$i.Bytes)}
}finally{$writer.Dispose()}
