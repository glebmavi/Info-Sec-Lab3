param(
    [int64[]]$FileSizes = @(1GB, 4GB, 10GB),
    [string[]]$Priorities = @("Low", "Normal", "High", "RealTime"),
    [int]$Iterations = 5,
    [string]$TestPath = "C:\FarBenchmarkTest",
    [string]$FarPath = "C:\Program Files\Far Manager\Far.exe",
    [string]$OutputCsvPath = "FarBenchmark_Results.csv"
)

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
    
    BenchmarkResult() {}
    
    BenchmarkResult([string]$priority, [string]$fileSize, [int]$iteration, [double]$copyTime, [bool]$useSystemCopy, [datetime]$timestamp) {
        $this.Priority = $priority
        $this.FileSize = $fileSize
        $this.Iteration = $iteration
        $this.CopyTime = $copyTime
        $this.UseSystemCopy = $useSystemCopy
        $this.Timestamp = $timestamp
    }
    
    # Метод для форматированного вывода
    [string] ToString() {
        return "$($this.Priority),$($this.FileSize),$($this.Iteration),$($this.CopyTime),$($this.UseSystemCopy),$($this.Timestamp)"
    }
}

function New-TestFile {
    param([string]$Path, [int64]$Size)
    
    $chunkSize = 1MB
    $stream = [System.IO.File]::Create($Path)
    
    try {
        $buffer = New-Object byte[] $chunkSize
        $rng = New-Object System.Random
        
        for ([int64]$bytesWritten = 0; $bytesWritten -lt $Size; $bytesWritten += $chunkSize) {
            $rng.NextBytes($buffer)
            $remaining = $Size - $bytesWritten
            if ($remaining -lt $chunkSize) {
                $writeSize = $remaining
            } else {
                $writeSize = $chunkSize
            }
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
        
        # Verify the change
        $updatedProcess = Get-Process -Id $process.Id
        if ($updatedProcess.PriorityClass -eq $priorityMap[$Priority]) {
            Write-Host "Priority successfully set to: $Priority"
            return $true
        } else {
            Write-Warning "Failed to set priority. Current: $($updatedProcess.PriorityClass)"
            return $false
        }
    }
}

function Set-FarSystemCopyConfig {
    param([bool]$Enable)
    
    Write-Host "Настройка Far: Use system copy routine = $Enable"
    
    # Даем время для активации окна Far Manager
    Start-Sleep -Seconds 1
    
    # Последовательность действий для настройки:
    # F9 -> O -> Y -> TAB -> Space -> Enter
    
    # F9 - открытие верхнего меню
    [System.Windows.Forms.SendKeys]::SendWait("{F9}")
    Start-Sleep -Milliseconds 300
    
    # O - выбор меню Options
    [System.Windows.Forms.SendKeys]::SendWait("O")
    Start-Sleep -Milliseconds 300
    
    # Y - выбор подменю System Settings  
    [System.Windows.Forms.SendKeys]::SendWait("Y")
    Start-Sleep -Milliseconds 300
    
    # TAB - один раз для перехода к чекбоксу "Use system copy routine"
    [System.Windows.Forms.SendKeys]::SendWait("{TAB}")
    Start-Sleep -Milliseconds 300
    
    # Space - установка/снятие галочки
    if ($Enable) {
        [System.Windows.Forms.SendKeys]::SendWait(" ")
        Write-Host "  Галочка 'Use system copy routine' установлена"
    } else {
        [System.Windows.Forms.SendKeys]::SendWait(" ")
        Write-Host "  Галочка 'Use system copy routine' снята"
    }
    Start-Sleep -Milliseconds 300
    
    # Enter - сохранение настроек и закрытие диалога
    [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")
    Start-Sleep -Milliseconds 300
    
    Write-Host "  Настройка применена успешно"
}

function Measure-FarCopy {
    param(
        [string]$SourceDir,
        [string]$SourceFile,
        [string]$DestFolder,
        [string]$Priority,
        [int]$Iteration
    )
    
    # Установка приоритета
    Set-FarPriority -Priority $Priority
    Start-Sleep -Milliseconds 500
    
    # Очистка целевой папки
    $fileName = [System.IO.Path]::GetFileName($SourceFile)
    $destPath = Join-Path $DestFolder $fileName
    if (Test-Path $destPath) {
        Remove-Item $destPath -Force | Out-Null
    }

    $currentPanel = Get-ChildItem -Path ($SourceDir) -File | Sort-Object Name

    Write-Host "currentPanel: $currentPanel"

    $FileIndex = 0
    for ($i = 0; $i -lt $currentPanel.Count; $i++) {
        if ($currentPanel[$i].Name -eq $fileName) {
            $FileIndex = $i
            break
        }
    }
    $FileIndex++

    Write-Host "Индекс файла $fileName = $FileIndex"
    
    # Подготовка Far к копированию DOWN until correct file -> F5 -> ENTER 
    Start-Sleep -Milliseconds 1000
    if ($FileIndex -gt 0 -and $Iteration -eq 1) {
        for ($i = 0; $i -lt $FileIndex; $i++) {
            [System.Windows.Forms.SendKeys]::SendWait("{DOWN}")
            Start-Sleep -Milliseconds 100
        }
    }
    
    # Начало копирования
    [System.Windows.Forms.SendKeys]::SendWait("{F5}")  # Копирование
    Start-Sleep -Milliseconds 300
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
    Start-Sleep -Seconds $([math]::Max($waitTime, 2))
    [System.Windows.Forms.SendKeys]::SendWait("{TAB}")    # Переключение на противоположную панель
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{DOWN}")   # Перемещение на файл
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{F8}")     # Удаление
    Start-Sleep -Milliseconds 300
    [System.Windows.Forms.SendKeys]::SendWait("{ENTER}")  # Подтверждение удаления
    Start-Sleep -Milliseconds 1000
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

function Export-BenchmarkResultsToCsv {
    param(
        [Parameter(Mandatory=$false)]
        [AllowEmptyCollection()]
        [System.Collections.ArrayList]$Results,
        [string]$OutputPath
    )
    
    if ($null -eq $Results -or $Results.Count -eq 0) {
        Write-Warning "Нет результатов для экспорта"
        return
    }
    
    try {
        # Преобразуем объекты BenchmarkResult в PSCustomObject для правильного экспорта
        $exportData = $Results | ForEach-Object {
            [PSCustomObject]@{
                Priority = $_.Priority
                FileSize = $_.FileSize
                Iteration = $_.Iteration
                CopyTime = $_.CopyTime
                UseSystemCopy = $_.UseSystemCopy
                Timestamp = $_.Timestamp
            }
        }
        
        # Экспорт в CSV с заголовками
        $exportData | Export-Csv -Path $OutputPath -Encoding UTF8 -NoTypeInformation -Force
        
        Write-Host "`n=== РЕЗУЛЬТАТЫ СОХРАНЕНЫ ===" -ForegroundColor Green
        Write-Host "Файл: $OutputPath" -ForegroundColor Cyan
        Write-Host "Всего записей: $($Results.Count)" -ForegroundColor Cyan
        
        # Статистика по результатам
        Write-Host "`n=== СТАТИСТИКА ===" -ForegroundColor Yellow
        
        # Группировка по UseSystemCopy
        $groupedBySystemCopy = $Results | Group-Object UseSystemCopy
        foreach ($group in $groupedBySystemCopy) {
            $mode = if ($group.Name -eq "True") { "С System Copy" } else { "Без System Copy" }
            $avgTime = ($group.Group | Measure-Object -Property CopyTime -Average).Average
            Write-Host "$mode - Среднее время: $([math]::Round($avgTime, 4)) сек" -ForegroundColor Cyan
        }
        
        # Группировка по приоритетам
        Write-Host "`nПо приоритетам:" -ForegroundColor Yellow
        $groupedByPriority = $Results | Group-Object Priority
        foreach ($group in $groupedByPriority) {
            $avgTime = ($group.Group | Measure-Object -Property CopyTime -Average).Average
            Write-Host "  $($group.Name): $([math]::Round($avgTime, 4)) сек (среднее)" -ForegroundColor Cyan
        }
        
        # Лучший результат
        $bestResult = $Results | Sort-Object CopyTime | Select-Object -First 1
        Write-Host "`nЛучший результат:" -ForegroundColor Green
        Write-Host "  Приоритет: $($bestResult.Priority)" -ForegroundColor Cyan
        Write-Host "  Размер файла: $($bestResult.FileSize)" -ForegroundColor Cyan
        Write-Host "  System Copy: $($bestResult.UseSystemCopy)" -ForegroundColor Cyan
        Write-Host "  Время: $([math]::Round($bestResult.CopyTime, 4)) сек" -ForegroundColor Cyan
        
    } catch {
        Write-Error "Ошибка при экспорте результатов: $_"
    }
}

# Основная логика выполнения
function Start-Benchmark {

    $results = New-Object System.Collections.ArrayList
    
    # Инициализация тестовой среды
    $directories = Initialize-TestEnvironment -TestPath $TestPath
    
    # Создание тестовых файлов
    Write-Host "Создание тестовых файлов..."
    $testFiles = @{}
    $idx = 1
    foreach ($size in $FileSizes) {
        $fileName = "testfile_$($idx)_$($size/1GB)GB.dat"
        $filePath = Join-Path $directories.Source $fileName
        
        if (-not (Test-Path $filePath)) {
            Write-Host "Создание файла: $fileName"
            # New-TestFile -Path $filePath -Size $size # TEMP DISABLED
        }
        
        $testFiles[$size] = $filePath
        $idx += 1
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
                Write-Host "Размер файла: $([math]::Round($fileSize/1GB, 4)) GB"

                # рестарт курсора
                foreach ($fileSize in $FileSizes) {
                    Start-Sleep -Milliseconds 100
                    [System.Windows.Forms.SendKeys]::SendWait("{UP}")
                }
                
                for ($i = 1; $i -le $Iterations; $i++) {
                    Write-Host "  Итерация $i..."
                    
                    $copyTime = Measure-FarCopy -SourceDir $directories.Source -SourceFile $filePath -DestFolder $directories.Destination -Priority $priority -Iteration $i
                    
                    if ($copyTime) {
                        if ($copyTime -is [array]) {
                            $copyTime = $copyTime[1]
                        }

                        $result = [BenchmarkResult]::new()
                        $result.Priority = $priority
                        $result.FileSize = "$([math]::Round($fileSize/1GB, 4)) GB"
                        $result.Iteration = $i
                        $result.CopyTime = $copyTime
                        $result.UseSystemCopy = $useSystemCopy
                        $result.Timestamp = (Get-Date)
                        [void]$results.Add($result)
                        
                        Write-Host "    Время копирования: $([math]::Round($copyTime, 4)) секунд" -ForegroundColor Cyan
                    }
                    
                    Start-Sleep -Seconds 3
                    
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
    Write-Host "=== ЗАПУСК ТЕСТИРОВАНИЯ FAR MANAGER ===" -ForegroundColor Green
    Write-Host ""
    
    $results = Start-Benchmark
    
    # Экспорт результатов в CSV
    if ($null -ne $results -and $results.Count -gt 0) {
        Export-BenchmarkResultsToCsv -Results $results -OutputPath $OutputCsvPath
    } else {
        Write-Warning "Тестирование не дало результатов"
    }
    
} catch {
    Write-Error "Ошибка выполнения: $_"
    Write-Error $_.ScriptStackTrace
} finally {
    # Завершение Far Manager на всякий случай
    Get-Process -Name "far" -ErrorAction SilentlyContinue | Stop-Process -Force
    
    Write-Host "`n=== ТЕСТИРОВАНИЕ ЗАВЕРШЕНО ===" -ForegroundColor Green
}