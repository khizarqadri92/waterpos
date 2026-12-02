<#
  STEP 1 - Create the live (real) database.
  * A new, empty database (the demo database stays for practice)
  * Your first branch and the owner account
  * New random passwords/secrets written into backend\.env
#>
param([switch]$Elevated)
. "$PSScriptRoot\common.ps1"
$script:WasElevated = $Elevated

Step "Create the live database"
Say "This makes a NEW empty database for real business. Your demo database is not touched."
Say "Products, prices, users and customers are added afterwards in the app (Settings)."

if (-not (Test-Path (Join-Path $DatabaseDir "run_all.sql"))) { Fail "database\run_all.sql not found. Run this from the water_pos\tools folder." }
$db = Get-DbSettings

Ask-SuperPassword

$name = Read-Default "Name for the live database" "water_pos_live"
if ($name -notmatch '^[a-z][a-z0-9_]{1,40}$') { Fail "Use lower-case letters, numbers and _ only." }
$exists = (Invoke-SuperSql "SELECT 1 FROM pg_database WHERE datname = $(Sql-Literal $name);").Text
if ($exists -eq "1") { Fail "A database called $name already exists. Choose another name, or delete it in pgAdmin first." }

Step "Your first branch"
$code = (Read-Default "Short branch code (letters/numbers, shown on invoices)" "LHR1").ToUpper()
if ($code -notmatch '^[A-Z0-9]{2,8}$') { Fail "Branch code must be 2-8 letters or numbers." }
$branch = Read-Line "Branch name (e.g. Johar Town)"
if ([string]::IsNullOrWhiteSpace($branch)) { Fail "Branch name is required." }

Step "Owner account (full control of the system)"
$ownerName = Read-Line "Owner's full name"
if ([string]::IsNullOrWhiteSpace($ownerName)) { Fail "Name is required." }
$ownerUser = (Read-Default "Owner username for signing in" "owner").ToLower()
if ($ownerUser -notmatch '^[a-z0-9_.]{3,30}$') { Fail "Username: 3-30 letters, numbers, dots or underscores." }
$ownerPw = Read-NewPassword "Owner password (at least 8 characters)"

Step "Creating database $name"
Invoke-SuperSql "CREATE DATABASE `"$name`";" | Out-Null
Push-Location $DatabaseDir
try {
    $psql = Find-PgTool "psql"
    $r = Invoke-Native $psql @("-h", $db.Host, "-p", "$($db.Port)", "-U", "postgres", "-d", $name, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-f", "run_all.sql")
    if (-not $r.Ok) { Fail "Installing the tables failed:`n$($r.Text)" }
} finally { Pop-Location }
Ok "Tables, functions and security installed"

$appPw = New-Secret 32
$basics = @"
SET ROLE water_owner;
INSERT INTO core.price_list (name) VALUES ('Standard');
INSERT INTO core.product_category (name, sort_order) VALUES ('Refill', 1), ('Bottles', 2), ('Packs', 3), ('Materials', 9);
INSERT INTO core.branch (code, name, default_price_list_id)
VALUES ($(Sql-Literal $code), $(Sql-Literal $branch.Trim()), (SELECT price_list_id FROM core.price_list WHERE name = 'Standard'));
INSERT INTO core.app_user (username, full_name, password_hash, role, default_branch_id)
VALUES ($(Sql-Literal $ownerUser), $(Sql-Literal $ownerName.Trim()), crypt($(Sql-Literal $ownerPw), gen_salt('bf', 10)), 'OWNER',
        (SELECT branch_id FROM core.branch WHERE code = $(Sql-Literal $code)));
RESET ROLE;
ALTER ROLE water_app PASSWORD $(Sql-Literal $appPw);
"@
Invoke-SuperSql $basics $name | Out-Null
Ok "Branch $code ($branch) and owner '$ownerUser' created"

Step "Updating backend\.env"
Set-EnvValues @{
    "DATABASE_URL"   = "postgresql://water_app:$appPw@$($db.Host):$($db.Port)/$name"
    "JWT_SECRET"     = (New-Secret 64)
    "SERVE_FRONTEND" = "true"
    "ENABLE_DOCS"    = "false"
    "SERVER_PORT"    = "$(Get-ServerPort)"
}
Ok "New database connection, new app password and new sign-in secret saved (old file kept as .env.bak-...)"
Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue

Step "Done"
Say "Next: run 2_build_app.bat, then 3_install_autostart.bat." "Green"
Say "Note: the app now uses '$name'. Everyone must sign in again. The demo users no longer exist here." "Yellow"
Pause-IfElevated
