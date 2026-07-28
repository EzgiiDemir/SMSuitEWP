// NotificationBridge — SM Mobile API'deki PUT engelinin (IIS/WebDAV, 405)
// bir geçici çözümü. Sadece POST kullanır (IIS bu fiili engellemiyor),
// doğrudan SQL Server'a (GIGASOFT DB) parametreli UPDATE'lerle yazar.
//
// Bu KALICI bir çözüm DEĞİLDİR — asıl düzeltme IIS'teki WebDAV modülünün
// kapatılmasıdır (bkz. backend_handoff/IIS_PUT_ENGELI_RAPORU.md). Bu servis
// sadece o düzeltme yapılana kadar "okundu işaretleme", "ayar kaydetme" ve
// "oturum/firma senkronizasyonu" özelliklerinin çalışmasını sağlar.
//
// Bağlantı dizesi ve API anahtarı KOD İÇİNDE TUTULMAZ — ortam değişkenlerinden
// okunur (bkz. README.md). Böylece bu dosya git'e girse bile sır sızmaz.

using Microsoft.Data.SqlClient;

var builder = WebApplication.CreateBuilder(args);

// Windows Service Control Manager (SCM) ile konuşabilmesi için — bu
// olmadan `sc.exe start` "hizmet zamanında yanıt vermedi" hatasıyla
// başarısız olur (konsol uygulaması SCM protokolünü bilmez).
builder.Host.UseWindowsService(options => { options.ServiceName = "NotificationBridge"; });

var connectionString = Environment.GetEnvironmentVariable("BRIDGE_DB_CONNECTION_STRING")
    ?? throw new InvalidOperationException(
        "BRIDGE_DB_CONNECTION_STRING ortam değişkeni ayarlanmamış. Bkz. README.md.");

var apiKey = Environment.GetEnvironmentVariable("BRIDGE_API_KEY")
    ?? throw new InvalidOperationException(
        "BRIDGE_API_KEY ortam değişkeni ayarlanmamış. Bkz. README.md.");

builder.Services.AddCors(options =>
{
    // Sadece dahili bir araç — mobil uygulama CORS'a tabi değil, ama web'de
    // test ederken (flutter run -d chrome) engele takılmamak için serbest.
    options.AddDefaultPolicy(p => p.AllowAnyOrigin().AllowAnyHeader().AllowAnyMethod());
});

var app = builder.Build();
app.UseCors();

// Basit paylaşılan-anahtar doğrulaması — bu servis internal bir ağda
// çalışsa da, DB'ye yazma yetkisi olan bir uç noktanın tamamen açık
// kalması istenmez. Ağdaki HERKESİN çağırabildiği bir servis değil.
app.Use(async (context, next) =>
{
    if (context.Request.Path.StartsWithSegments("/bridge/health"))
    {
        await next();
        return;
    }
    if (!context.Request.Headers.TryGetValue("X-Bridge-Key", out var key) || key != apiKey)
    {
        context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        await context.Response.WriteAsync("Gecersiz veya eksik X-Bridge-Key.");
        return;
    }
    await next();
});

app.MapGet("/bridge/health", () => Results.Ok(new { status = "ok", time = DateTime.UtcNow }));

// POST /bridge/notifications/{id}/read
app.MapPost("/bridge/notifications/{id:long}/read", async (long id) =>
{
    await using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    await using var cmd = new SqlCommand(
        "UPDATE dbo.NOTIFICATION_LOG SET IS_READ = 1, READ_DATE = GETDATE() WHERE ID = @id", conn);
    cmd.Parameters.AddWithValue("@id", id);
    var rows = await cmd.ExecuteNonQueryAsync();
    return Results.Ok(new { updated = rows });
});

// POST /bridge/notifications/read-all?userCode=999
app.MapPost("/bridge/notifications/read-all", async (string userCode) =>
{
    await using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    await using var cmd = new SqlCommand(
        "UPDATE dbo.NOTIFICATION_LOG SET IS_READ = 1, READ_DATE = GETDATE() WHERE USER_CODE = @userCode AND IS_READ = 0", conn);
    cmd.Parameters.AddWithValue("@userCode", userCode);
    var rows = await cmd.ExecuteNonQueryAsync();
    return Results.Ok(new { updated = rows });
});

// POST /bridge/notification-settings/{type}  (body: NotificationSettingUpdate)
app.MapPost("/bridge/notification-settings/{type:int}", async (int type, NotificationSettingUpdate body) =>
{
    await using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    await using var cmd = new SqlCommand(@"
        UPDATE dbo.NOTIFICATION_SETTINGS
        SET IS_ENABLED = @isEnabled,
            TRIGGER_HOURS = @triggerHours,
            MIN_STOK_ESIGI = @minStokEsigi,
            PRICE_INDEX = @priceIndex,
            MIN_PROFIT_MARGIN = @minProfitMargin,
            CURRENT_CODE = @currentCode,
            UPDATE_DATE = GETDATE()
        WHERE USER_CODE = @userCode AND NOTIFICATION_TYPE = @type", conn);
    cmd.Parameters.AddWithValue("@isEnabled", body.IsEnabled);
    cmd.Parameters.AddWithValue("@triggerHours", (object?)body.TriggerHours ?? DBNull.Value);
    cmd.Parameters.AddWithValue("@minStokEsigi", (object?)body.MinStokEsigi ?? DBNull.Value);
    cmd.Parameters.AddWithValue("@priceIndex", (object?)body.PriceIndex ?? DBNull.Value);
    cmd.Parameters.AddWithValue("@minProfitMargin", (object?)body.MinProfitMargin ?? DBNull.Value);
    cmd.Parameters.AddWithValue("@currentCode", (object?)body.CurrentCode ?? DBNull.Value);
    cmd.Parameters.AddWithValue("@userCode", body.UserCode);
    cmd.Parameters.AddWithValue("@type", type);
    var rows = await cmd.ExecuteNonQueryAsync();
    return Results.Ok(new { updated = rows });
});

// POST /bridge/session?userCode=999&firmCode=4
app.MapPost("/bridge/session", async (string userCode, int firmCode) =>
{
    await using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    await using var cmd = new SqlCommand(
        "UPDATE dbo.NOTIFICATION_SETTINGS SET FIRM_CODE = @firmCode WHERE USER_CODE = @userCode", conn);
    cmd.Parameters.AddWithValue("@firmCode", firmCode);
    cmd.Parameters.AddWithValue("@userCode", userCode);
    var rows = await cmd.ExecuteNonQueryAsync();
    return Results.Ok(new { updated = rows });
});

// POST /bridge/logout?userCode=999
app.MapPost("/bridge/logout", async (string userCode) =>
{
    await using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    await using var cmd = new SqlCommand(
        "UPDATE dbo.NOTIFICATION_SETTINGS SET FIRM_CODE = NULL WHERE USER_CODE = @userCode", conn);
    cmd.Parameters.AddWithValue("@userCode", userCode);
    var rows = await cmd.ExecuteNonQueryAsync();
    return Results.Ok(new { updated = rows });
});

app.Run();

record NotificationSettingUpdate(
    string UserCode,
    bool IsEnabled,
    string? TriggerHours,
    int? MinStokEsigi,
    int? PriceIndex,
    decimal? MinProfitMargin,
    string? CurrentCode);
