# Pull upstream Silo into the livetv branch, push, run the Live TV CI and show
# what differs from upstream. Runs on Windows (PowerShell 5.1+), needs git and gh.
#
#   powershell -ExecutionPolicy Bypass -File scripts\livetv-sync.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\livetv-sync.ps1 -AllTests
#
# Remotes (set up in Phase 0, see LiveTV-Design/UPSTREAM_TOUCHPOINTS.md):
#   origin   = your fork (push here)
#   upstream = Silo-Server/silo-apple (never pushed to)

param(
    [string]$Branch = "livetv",
    # gh must never fall back to its default repo, which can be upstream.
    [string]$Repo = "b78691/silo-apple",
    [switch]$AllTests,
    [switch]$NoCI
)

$ErrorActionPreference = "Stop"

function Invoke-Git {
    git @args
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed ($LASTEXITCODE)" }
}

Set-Location (git rev-parse --show-toplevel)

# Same settings as Phase 0, in case this is a fresh clone.
Invoke-Git config core.autocrlf false
Invoke-Git config core.longpaths true
Invoke-Git config rerere.enabled true
Invoke-Git config rerere.autoupdate true

if ((git status --porcelain) -ne $null) {
    throw "The working tree has uncommitted changes. Commit or stash them first."
}
if ((git remote) -notcontains "upstream") {
    Invoke-Git remote add upstream https://github.com/Silo-Server/silo-apple.git
}

Write-Host "== Fetching upstream" -ForegroundColor Cyan
Invoke-Git fetch upstream --prune
Invoke-Git checkout $Branch

Write-Host "== Merging upstream/main into $Branch (rerere on)" -ForegroundColor Cyan
git merge --no-edit upstream/main
if ($LASTEXITCODE -ne 0) {
    # rerere may already have resolved every conflict it has seen before.
    $unresolved = git diff --name-only --diff-filter=U
    if ($unresolved) {
        Write-Host "Merge conflicts to resolve by hand:" -ForegroundColor Yellow
        $unresolved | ForEach-Object { Write-Host "  $_" }
        Write-Host "Hooks are listed in LiveTV-Design/UPSTREAM_TOUCHPOINTS.md."
        Write-Host "Fix them, 'git add' the files, 'git commit', then run this script again."
        exit 1
    }
    Invoke-Git commit --no-edit
}

Write-Host "== Pushing $Branch to origin" -ForegroundColor Cyan
Invoke-Git push origin $Branch

if (-not $NoCI) {
    Write-Host "== Running Live TV CI" -ForegroundColor Cyan
    $scope = if ($AllTests) { "all" } else { "livetv" }
    gh workflow run livetv-ci.yml -R $Repo --ref $Branch -f tests=$scope
    Start-Sleep -Seconds 10
    $runId = gh run list -R $Repo --workflow livetv-ci.yml --branch $Branch --limit 1 --json databaseId --jq ".[0].databaseId"
    gh run watch $runId -R $Repo --exit-status --interval 60
    if ($LASTEXITCODE -ne 0) {
        Write-Host "CI failed: gh run view $runId -R $Repo --log-failed" -ForegroundColor Red
    } else {
        Write-Host "CI passed." -ForegroundColor Green
    }
}

Write-Host "== What differs from upstream/main" -ForegroundColor Cyan
git diff upstream/main --stat
Write-Host ""
Write-Host "Expected: only LiveTV-Design/, iosApp/iosApp/tvOS/LiveTV/, iosApp/Tests/LiveTV/,"
Write-Host ".github/workflows/livetv-ci.yml, .github/workflows/livetv-upstream-sync.yml, scripts/livetv-sync.ps1, AGENTS.md"
Write-Host "and the hook files in UPSTREAM_TOUCHPOINTS.md."
$unexpected = git diff upstream/main --name-only | Where-Object {
    $_ -notmatch '^(LiveTV-Design/|iosApp/iosApp/tvOS/LiveTV/|iosApp/Tests/LiveTV/|\.github/workflows/livetv-ci\.yml$|scripts/livetv-sync\.ps1$|AGENTS\.md$|\.github/workflows/livetv-upstream-sync\.yml$|iosApp/iosApp/tvOS/Navigation/TVTopMenuBar\.swift$|iosApp/iosApp/tvOS/Navigation/TVMainTabView\.swift$|iosApp/project\.yml$)'
}
if ($unexpected) {
    Write-Host "Unexpected files differ from upstream:" -ForegroundColor Yellow
    $unexpected | ForEach-Object { Write-Host "  $_" }
}
