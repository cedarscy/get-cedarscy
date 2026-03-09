#Requires -Version 5.1
<#
.SYNOPSIS
    CedarsBooks One-Click Installer for Windows
.DESCRIPTION
    Installs CedarsBooks — Cyprus Accounting Software — using Docker.
    Run: irm https://raw.githubusercontent.com/cedarscy/cedarsbooks/main/installer/install.ps1 | iex
#>

$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"

$REPO_OWNER    = "cedarscy"
$REPO_NAME     = "cedarsbooks"
$INSTALL_DIR   = "$env:USERPROFILE\CedarsBooks"
$FRONTEND_PORT = 1430
$BACKEND_PORT  = 8000
$REGISTRY      = "ghcr.io"
$VERSION       = "latest"

function Write-Banner {
    Clear-Host
    Write-Host ""
    Write-Host "  ╔════════════════════════════════════════════════════╗" -ForegroundColor Cyan
    Write-Host "  ║                                                    ║" -ForegroundColor Cyan
    Write-Host "  ║   ██████╗ ███████╗██████╗  █████╗ ██████╗ ███████╗║" -ForegroundColor Cyan
    Write-Host "  ║  ██╔════╝ ██╔════╝██╔══██╗██╔══██╗██╔══██╗██╔════╝║" -ForegroundColor Cyan
    Write-Host "  ║  ██║      █████╗  ██║  ██║███████║██████╔╝███████╗ ║" -ForegroundColor Cyan
    Write-Host "  ║  ██║      ██╔══╝  ██║  ██║██╔══██║██╔══██╗╚════██║ ║" -ForegroundColor Cyan
    Write-Host "  ║  ╚██████╗ ███████╗██████╔╝██║  ██║██║  ██║███████║ ║" -ForegroundColor Cyan
    Write-Host "  ║   ╚═════╝ ╚══════╝╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝║" -ForegroundColor Cyan
    Write-Host "  ║                                                    ║" -ForegroundColor Cyan
    Write-Host "  ║        Cyprus Accounting Software                  ║" -ForegroundColor Cyan
    Write-Host "  ║        Installer v1.0                              ║" -ForegroundColor Cyan
    Write-Host "  ╚════════════════════════════════════════════════════╝" -ForegroundColor Cyan
    Write-Host ""
}

function Write-Step  { param([int]$n, [int]$total, [string]$msg); Write-Host "  [$n/$total] $msg" -ForegroundColor Yellow }
function Write-OK    { param([string]$msg); Write-Host "       ✓  $msg" -ForegroundColor Green }
function Write-Info  { param([string]$msg); Write-Host "       →  $msg" -ForegroundColor Gray }
function Write-Fail  { param([string]$msg); Write-Host "       ✗  $msg" -ForegroundColor Red; exit 1 }
function Write-Warn  { param([string]$msg); Write-Host "       ⚠  $msg" -ForegroundColor Yellow }

function New-Secret {
    param([int]$Length = 48)
    $bytes = New-Object byte[] $Length
    [Security.Cryptography.RNGCryptoServiceProvider]::Create().GetBytes($bytes)
    return [Convert]::ToBase64String($bytes).Replace('+','').Replace('/','').Replace('=','').Substring(0, $Length)
}

# ────────────────────────────────────────────────────────────────────────────
Write-Banner

# ── STEP 1: Prerequisites ────────────────────────────────────────────────────
Write-Step 1 5 "Checking prerequisites..."

# Docker
$docker = Get-Command docker -ErrorAction SilentlyContinue
if (-not $docker) {
    Write-Host ""
    Write-Host "  Docker Desktop is required but not installed." -ForegroundColor Red
    Write-Host "  Download from: https://www.docker.com/products/docker-desktop" -ForegroundColor White
    Write-Host ""
    $open = Read-Host "  Open download page? (Y/n)"
    if ($open -ne 'n') { Start-Process "https://www.docker.com/products/docker-desktop" }
    exit 1
}
Write-OK "Docker $(docker --version --format '{{.Version}}' 2>&1)"

# Docker daemon running?
$dockerRunning = $false
try { docker info 2>&1 | Out-Null; $dockerRunning = $true } catch {}
if (-not $dockerRunning) {
    Write-Info "Docker Desktop is not running. Attempting to start..."
    $desktopPaths = @(
        "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe",
        "$env:LocalAppData\Docker\Docker Desktop.exe"
    )
    $started = $false
    foreach ($p in $desktopPaths) {
        if (Test-Path $p) { Start-Process $p; $started = $true; break }
    }
    if (-not $started) {
        Write-Fail "Cannot find Docker Desktop. Please start it manually and re-run."
    }
    Write-Info "Waiting for Docker to start (up to 60s)..."
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep 5
        try { docker info 2>&1 | Out-Null; $dockerRunning = $true; break } catch {}
    }
    if (-not $dockerRunning) { Write-Fail "Docker did not start in time. Please start Docker Desktop manually and re-run." }
}
Write-OK "Docker daemon is running"

# Port availability
foreach ($port in @($FRONTEND_PORT, $BACKEND_PORT)) {
    $inUse = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if ($inUse) { Write-Warn "Port $port is in use. CedarsBooks will try to bind it — stop conflicting services first." }
    else { Write-OK "Port $port is available" }
}

# ── STEP 2: Install directory ────────────────────────────────────────────────
Write-Step 2 5 "Setting up installation directory..."

if (Test-Path "$INSTALL_DIR\docker-compose.yml") {
    Write-Warn "CedarsBooks is already installed at $INSTALL_DIR"
    $upgrade = Read-Host "  Upgrade to latest version? (Y/n)"
    if ($upgrade -eq 'n') { Write-Info "Cancelled."; exit 0 }
    $isUpgrade = $true
} else {
    $isUpgrade = $false
    New-Item -ItemType Directory -Path $INSTALL_DIR -Force | Out-Null
}
Write-OK "Directory: $INSTALL_DIR"

# Generate secrets (skip on upgrade — keep existing)
if (-not $isUpgrade) {
    $DB_PASSWORD = New-Secret 32
    $JWT_SECRET  = New-Secret 48

    $envContent = @"
# CedarsBooks Configuration
# Generated by installer on $(Get-Date -Format 'yyyy-MM-dd HH:mm')
# DO NOT SHARE THIS FILE — it contains your database password and JWT secret

DB_USER=cedars
DB_PASSWORD=$DB_PASSWORD
DB_NAME=cedarsbooks
JWT_SECRET=$JWT_SECRET
FRONTEND_PORT=$FRONTEND_PORT
BACKEND_PORT=$BACKEND_PORT
GEMINI_API_KEY=
"@
    Set-Content "$INSTALL_DIR\.env" $envContent -Encoding UTF8
    Write-OK "Secrets generated and saved to .env"
} else {
    Write-OK "Keeping existing .env (secrets preserved)"
}

# Write docker-compose.yml
$composeContent = @"
version: "3.9"

services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_USER: `${DB_USER:-cedars}
      POSTGRES_PASSWORD: `${DB_PASSWORD}
      POSTGRES_DB: `${DB_NAME:-cedarsbooks}
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U `${DB_USER:-cedars}"]
      interval: 5s
      timeout: 5s
      retries: 20
    restart: always

  backend:
    image: $REGISTRY/$REPO_OWNER/cedarsbooks-backend:$VERSION
    depends_on:
      db:
        condition: service_healthy
    environment:
      DATABASE_URL: postgresql+asyncpg://`${DB_USER:-cedars}:`${DB_PASSWORD}@db:5432/`${DB_NAME:-cedarsbooks}
      SECRET_KEY: `${JWT_SECRET}
      CORS_ORIGINS: '["http://localhost:`${FRONTEND_PORT:-1430}"]'
      GEMINI_API_KEY: `${GEMINI_API_KEY:-}
    volumes:
      - uploads:/app/uploads
    restart: always

  frontend:
    image: $REGISTRY/$REPO_OWNER/cedarsbooks-frontend:$VERSION
    depends_on:
      - backend
    ports:
      - "`${FRONTEND_PORT:-1430}:80"
    restart: always

  # Internal port for API access
  backend-port:
    image: $REGISTRY/$REPO_OWNER/cedarsbooks-backend:$VERSION
    network_mode: "service:backend"
    entrypoint: []
    command: []
    profiles: ["disabled"]

volumes:
  pgdata:
  uploads:
"@
Set-Content "$INSTALL_DIR\docker-compose.yml" $composeContent -Encoding UTF8
Write-OK "docker-compose.yml written"

# Write management script
$manageScript = @'
# CedarsBooks Management Script
param([string]$Command = "help")

$INSTALL_DIR = $PSScriptRoot
Set-Location $INSTALL_DIR

switch ($Command) {
    "start"   { docker compose up -d; Write-Host "CedarsBooks started → http://localhost:1430" }
    "stop"    { docker compose down }
    "restart" { docker compose restart }
    "logs"    { docker compose logs -f }
    "update"  {
        Write-Host "Pulling latest images..."
        docker compose pull
        docker compose up -d
        Write-Host "Updated to latest version."
    }
    "status"  { docker compose ps }
    "backup"  {
        $ts = Get-Date -Format "yyyyMMdd-HHmmss"
        $file = "$INSTALL_DIR\backup-$ts.sql"
        docker compose exec db pg_dump -U cedars cedarsbooks | Out-File $file -Encoding UTF8
        Write-Host "Backup saved: $file"
    }
    default {
        Write-Host "CedarsBooks Management"
        Write-Host ""
        Write-Host "  .\manage.ps1 start    - Start CedarsBooks"
        Write-Host "  .\manage.ps1 stop     - Stop CedarsBooks"
        Write-Host "  .\manage.ps1 restart  - Restart services"
        Write-Host "  .\manage.ps1 logs     - View live logs"
        Write-Host "  .\manage.ps1 update   - Pull latest version"
        Write-Host "  .\manage.ps1 status   - Show container status"
        Write-Host "  .\manage.ps1 backup   - Backup database"
    }
}
'@
Set-Content "$INSTALL_DIR\manage.ps1" $manageScript -Encoding UTF8
Write-OK "manage.ps1 written"

# ── STEP 3: Pull images ──────────────────────────────────────────────────────
Write-Step 3 5 "Pulling Docker images (this may take a few minutes)..."

Set-Location $INSTALL_DIR

Write-Info "Pulling backend image..."
docker pull "$REGISTRY/$REPO_OWNER/cedarsbooks-backend:$VERSION"
Write-OK "Backend image ready"

Write-Info "Pulling frontend image..."
docker pull "$REGISTRY/$REPO_OWNER/cedarsbooks-frontend:$VERSION"
Write-OK "Frontend image ready"

# ── STEP 4: First-time setup ─────────────────────────────────────────────────
Write-Step 4 5 "Starting services & running setup..."

Write-Info "Starting database..."
docker compose up -d db
Start-Sleep 8

Write-Info "Running database migrations..."
docker compose run --rm backend alembic upgrade head
Write-OK "Database schema ready"

if (-not $isUpgrade) {
    Write-Host ""
    Write-Host "  ─────────────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "  Create your admin account:" -ForegroundColor White
    Write-Host "  ─────────────────────────────────────────────────────" -ForegroundColor DarkGray
    $adminEmail = Read-Host "  Email address"
    $adminPass  = Read-Host "  Password (min 8 characters)" -AsSecureString
    $adminPassPlain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($adminPass)
    )
    $company = Read-Host "  Company name"

    $setupScript = "python -c `"
import asyncio, sys, os
sys.path.insert(0, '/app')
os.environ.setdefault('DATABASE_URL', os.environ.get('DATABASE_URL', ''))
from scripts.initial_setup import run_setup
asyncio.run(run_setup(email='$adminEmail', password='$adminPassPlain', company='$company'))
print('Setup complete')
`""
    docker compose run --rm backend sh -c $setupScript
    Write-OK "Admin account created: $adminEmail"
}

# Start all services
Write-Info "Starting all services..."
docker compose up -d
Start-Sleep 5
Write-OK "All services running"

# ── STEP 5: Done ─────────────────────────────────────────────────────────────
Write-Step 5 5 "Installation complete!"

$url = "http://localhost:$FRONTEND_PORT"

Write-Host ""
Write-Host "  ╔════════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "  ║                                                        ║" -ForegroundColor Green
Write-Host "  ║   ✓  CedarsBooks is ready!                            ║" -ForegroundColor Green
Write-Host "  ║                                                        ║" -ForegroundColor Green
Write-Host "  ║   Open:  http://localhost:$FRONTEND_PORT                       ║" -ForegroundColor Green
if (-not $isUpgrade) {
Write-Host "  ║   Login: $adminEmail" -ForegroundColor Green
}
Write-Host "  ║                                                        ║" -ForegroundColor Green
Write-Host "  ║   Manage:  cd $INSTALL_DIR    ║" -ForegroundColor Green
Write-Host "  ║            .\manage.ps1 help                           ║" -ForegroundColor Green
Write-Host "  ║                                                        ║" -ForegroundColor Green
Write-Host "  ║   Docs:   https://github.com/$REPO_OWNER/$REPO_NAME          ║" -ForegroundColor Green
Write-Host "  ╚════════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""

Start-Process $url
