// backend_handoff/api/IEwpFirmConnectionResolver.cs
//
// TASLAK — YENİ (06.07.2026). Bu arayüzün gerçek implementasyonunu YAZMANIZA
// GEREK YOK — SM Mobile API'de X-FirmCode header'ından doğru firma
// veritabanına bağlanma mantığı zaten var (EmpDashboard/StkCards/
// CurrentCards endpoint'leri bunu her istekte yapıyor). Sadece o mevcut
// mantığı bu arayüzün arkasına taşıyın (veya doğrudan mevcut servisinizi
// bu arayüze uyarlayın) — EWP repository'leri connection string'i nereden
// aldığını bilmek zorunda değil.
//
// Program.cs'e eklenecek (örnek — kendi mevcut servisinizin adını kullanın):
//   builder.Services.AddScoped<IEwpFirmConnectionResolver, YourExistingFirmResolver>();

using System.Threading;
using System.Threading.Tasks;

namespace SmMobileApi.Ewp;

public interface IEwpFirmConnectionResolver
{
    /// <param name="firmCode">X-FirmCode header değeri (GIGASOFT.FIRMS.CODE).</param>
    /// <returns>O firmanın veritabanına bağlanacak connection string.</returns>
    Task<string> ResolveConnectionStringAsync(string firmCode, CancellationToken ct);
}
