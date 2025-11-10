param(
    [int[]]$FileSizes = @(100MB),  # Меньшие размеры для теста
    [string[]]$Priorities = @("Normal"),
    [int]$Iterations = 1,
    [string]$TestPath = "C:\FarBenchmarkTest",
    [string]$FarPath = "C:\Program Files\Far Manager\Far.exe"
)

# param(
#     [int[]]$FileSizes = @(1GB, 4GB, 10GB),
#     [string[]]$Priorities = @("Low", "Normal", "High", "RealTime"),
#     [int]$Iterations = 3,
#     [string]$TestPath = "C:\FarBenchmark",
#     [string]$FarPath = "C:\Program Files\Far Manager\Far.exe"
# )

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Функции для UI автоматизации
Add-Type @"
    using System;
    using System.Runtime.InteropServices;
    
    public class Win32 {
        [DllImport("user32.dll")]
        public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
        
        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);
        
        [DllImport("user32.dll")]
        public static extern bool PostMessage(IntPtr hWnd, uint Msg, int wParam, int lParam);
        
        [DllImport("user32.dll")]
        public static extern int ShowWindow(IntPtr hwnd, int nCmdShow);
        
        public const uint WM_KEYDOWN = 0x0100;
        public const uint WM_KEYUP = 0x0101;
        public const int VK_F5 = 0x74;
        public const int VK_ENTER = 0x0D;
        public const int VK_TAB = 0x09;
        public const int SW_RESTORE = 9;
    }
"@

class BenchmarkResult {
    [string]$Priority
    [string]$FileSize
    [int]$Iteration
    [double]$CopyTime
    [bool]$UseSystemCopy
    [datetime]$Timestamp
}

function New-TestFile {
    param([string]$Path, [int64]$Size)
    
    $chunkSize = 1MB
    $stream = [System.IO.File]::Create($Path)
    
    try {
        $buffer = New-Object byte[] $chunkSize
        $rng = New-Object System.Random
        
        for ($bytesWritten = 0; $bytesWritten -lt $Size; $bytesWritten += $chunkSize) {
            $rng.NextBytes($buffer)
            $writeSize = [Math]::Min($chunkSize, $Size - $bytesWritten)
            $stream.Write($buffer, 0, $writeSize)
        }
    }
    finally {
        $stream.Close()
    }
}

function Set-FarPriority {
    param([string]$Priority)
    
    $priorityMap = @{
        "Low" = [System.Diagnostics.ProcessPriorityClass]::Idle
        "BelowNormal" = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
        "Normal" = [System.Diagnostics.ProcessPriorityClass]::Normal
        "AboveNormal" = [System.Diagnostics.ProcessPriorityClass]::AboveNormal
        "High" = [System.Diagnostics.ProcessPriorityClass]::High
        "RealTime" = [System.Diagnostics.ProcessPriorityClass]::RealTime
    }
    
    $process = Get-Process -Name "far" -ErrorAction SilentlyContinue
    if ($process) {
        $process.PriorityClass = $priorityMap[$Priority]
        Write-Host "Установлен приоритет Far: $Priority"
    }
}

function Set-FarSystemCopyConfig {
    param([bool]$Enable)
    
    Write-Host "Настройка Far: Use system copy routine = $Enable"
    
    # Даем время для активации окна Far Manager
    Start-Sleep -Seconds 2
    
    # Последовательность действий для настройки:
    # F9 -> O -> Y -> TAB -> Space -> Enter
    
    # F9 - открытие верхнего меню
    [System.Windows.Forms.SendKeys]::SendWait("{F9}")
    Start-Sleep -Milliseconds 500
    
    # O - выбор меню Options (первая буква обычно выбирает пункт)
    [System.Windows.Forms.SendKeys]::SendWait("O")
    Start-Sleep -Milliseconds 500
    
    # Y - выбор подменю System Settings  
    [System.Windows.Forms.SendKeys]::SendWait("Y")
    Start-Sleep -Milliseconds 500
    
    # TAB - один раз для перехода к чекбоксу "Use system copy routine"
    [System.Windows.Forms.SendKeys]::SendWait("{TAB}")
    Start-Sleep -Milliseconds 300
    
    # Space - установка/снятие галочки
    if ($Enable) {
        # Если галочка не установлена - устанавливаем
        [System.Windows.Forms.SendKeys]::SendWait(" ")
        Write-Host "  Галочка 'Use system copy routine' установлена"
    } else {
        # Если галочка установлена - снимаем  
        [System.Windows.Forms.SendKeys]::SendWait(" ")
        Write-Host "  Галочка 'Use system copy routine' снята"
    }
    Start-Sleep -Milliseconds 300
    
    # Enter - сохранение настроек и закрытие диалога
    [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")
    Start-Sleep -Seconds 1
    
    Write-Host "  Настройка применена успешно"
}

function Measure-FarCopy {
    param(
        [string]$SourceFile,
        [string]$DestFolder,
        [string]$Priority
    )
    
    # Установка приоритета
    Set-FarPriority -Priority $Priority
    
    # Очистка целевой папки
    $fileName = [System.IO.Path]::GetFileName($SourceFile)
    $destPath = Join-Path $DestFolder $fileName
    if (Test-Path $destPath) {
        Remove-Item $destPath -Force
    }

    $currentPanel = Get-ChildItem -Path (Get-Location) -File | Sort-Object Name
    $FileIndex = 0
    for ($i = 0; $i -lt $currentPanel.Count; $i++) {
        if ($currentPanel[$i].Name -eq $fileName) {
            $FileIndex = $i
            break
        }
    }
    $FileIndex++

    Write-Host "Индекс файла $fileName = $FileIndex"
    
    # Подготовка Far к копированию DOWN_ARROW until correct file -> F5 -> ENTER 
    Start-Sleep -Seconds 1
    if ($FileIndex -gt 0) {
        for ($i = 0; $i -lt $FileIndex; $i++) {
            [System.Windows.Forms.SendKeys]::SendWait("{DOWN}")
            Start-Sleep -Milliseconds 100
        }
    }
    
    # Начало копирования
    [System.Windows.Forms.SendKeys]::SendWait("{F5}")  # Копирование
    Start-Sleep -Milliseconds 500
    [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")  # Подтверждение
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    
    # Проверка завершения копирования
    $maxWaitTime = 300  # 5 минут максимум
    $waitTime = 0
    $sourceSize = (Get-Item $SourceFile).Length
    
    # Ждем появления файла
    while (-not (Test-Path $destPath) -and $waitTime -lt $maxWaitTime) {
        Start-Sleep -Milliseconds 100
        $waitTime += 0.1
    }
    
    # Ждем полного копирования (проверяем размер)
    while ($waitTime -lt $maxWaitTime) {
        if (Test-Path $destPath) {
            $destSize = (Get-Item $destPath).Length
            
            if ($destSize -eq $sourceSize) {
                break
            }
        }
        
        Start-Sleep -Milliseconds 100
        $waitTime += 0.1
    }
    
    $stopwatch.Stop()
    
    if ($waitTime -ge $maxWaitTime) {
        Write-Warning "Копирование заняло слишком много времени, возможно зависло"
        return $null
    }

    # Очистка копированного файла TAB -> F8 -> ENTER
    Start-Sleep -Seconds 2
    [System.Windows.Forms.SendKeys]::SendWait("{TAB}")    # Переключение на противоположную панель
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{DOWN}")   # Перемещение на файл
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{F8}")     # Удаление
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")  # Подтверждение удаления
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{TAB}")    # Возврат на исходную панель
    
    return $stopwatch.Elapsed.TotalSeconds
}

function Initialize-TestEnvironment {
    param([string]$TestPath)
    
    # Создание тестовых папок
    $sourceDir = Join-Path $TestPath "Source"
    $destDir = Join-Path $TestPath "Destination"
    
    New-Item -ItemType Directory -Path $sourceDir -Force | Out-Null
    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    
    return @{
        Source = $sourceDir
        Destination = $destDir
    }
}

# Основная логика выполнения
function Start-Benchmark {

    $results = @()
    
    # Инициализация тестовой среды
    $directories = Initialize-TestEnvironment -TestPath $TestPath
    
    # Создание тестовых файлов
    Write-Host "Создание тестовых файлов..."
    $testFiles = @{}
    foreach ($size in $FileSizes) {
        $fileName = "testfile_$($size/1GB)GB.dat"
        $filePath = Join-Path $directories.Source $fileName
        
        if (-not (Test-Path $filePath)) {
            Write-Host "Создание файла: $fileName"
            New-TestFile -Path $filePath -Size $size
        }
        
        $testFiles[$size] = $filePath
    }
    
    # Запуск Far Manager
    Write-Host "Запуск Far Manager..."
    Start-Process -FilePath $FarPath -ArgumentList "/p $($directories.Source) /p $($directories.Destination)" -WindowStyle Maximized
    Start-Sleep -Seconds 2
    
    # Активация окна Far
    $farWindow = Get-Process -Name "far" | Where-Object { $_.MainWindowTitle } | Select-Object -First 1
    if ($farWindow) {
        [Win32]::SetForegroundWindow($farWindow.MainWindowHandle)
        [Win32]::ShowWindow($farWindow.MainWindowHandle, [Win32]::SW_RESTORE)
    }
    
    Start-Sleep -Seconds 1
    
    # Тестирование для разных настроек System Copy Routine
    foreach ($useSystemCopy in @($false, $true)) {
        if ($useSystemCopy) {
            Write-Host "`n=== ТЕСТИРОВАНИЕ С SYSTEM COPY ROUTINE ===" -ForegroundColor Yellow
        } else {
            Write-Host "`n=== ТЕСТИРОВАНИЕ БЕЗ SYSTEM COPY ROUTINE ===" -ForegroundColor Yellow
        }
        
        # Настройка Far
        Set-FarSystemCopyConfig -Enable $useSystemCopy
        
        foreach ($priority in $Priorities) {
            Write-Host "`nПриоритет: $priority" -ForegroundColor Green
            
            foreach ($fileSize in $FileSizes) {
                $filePath = $testFiles[$fileSize]
                Write-Host "Размер файла: $($fileSize/1GB) GB"
                
                for ($i = 1; $i -le $Iterations; $i++) {
                    Write-Host "  Итерация $i..."
                    
                    $copyTime = Measure-FarCopy -SourceFile $filePath -DestFolder $directories.Destination -Priority $priority
                    
                    if ($copyTime) {
                        $result = [BenchmarkResult]@{
                            Priority = $priority
                            FileSize = "$($fileSize/1GB)GB"
                            Iteration = $i
                            CopyTime = $copyTime
                            UseSystemCopy = $useSystemCopy
                            Timestamp = Get-Date
                        }
                        $results += $result
                        
                        Write-Host "    Время копирования: $copyTime секунд" -ForegroundColor Cyan
                    }
                    
                    # Ожидание между итерациями
                    if ($i -lt $Iterations) {
                        Start-Sleep -Seconds 5
                    }
                }
                
                # Очистка после каждого размера файла
                Get-ChildItem $directories.Destination | Remove-Item -Force
            }
        }
    }
    
    # Завершение Far Manager
    $farProcess = Get-Process -Name "far" -ErrorAction SilentlyContinue
    if ($farProcess) {
        $farProcess.CloseMainWindow()
        Start-Sleep -Seconds 2
        if (!$farProcess.HasExited) {
            $farProcess | Stop-Process -Force
        }
    }
    
    return $results
}

# Основное выполнение
try {
    Write-Host "Запуск тестирования Far Manager..." -ForegroundColor Green
    
    $results = Start-Benchmark
    
    # Экспорт результатов
    $csvPath = "FarBenchmark_Results.csv"
    $results | Export-Csv -Path $csvPath -Encoding UTF8 -NoTypeInformation
    Write-Host "Результаты сохранены: $csvPath"
    
} catch {
    Write-Error "Ошибка выполнения: $_"
} finally {
    # Завершение Far Manager на всякий случай
    Get-Process -Name "far" -ErrorAction SilentlyContinue | Stop-Process -Force
}