using System;
using System.Net.Http;
using System.Net.Security;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
namespace PveAccess {
  public static class PinnedHandler {
    public static string Normalize(string fp) {
      return (fp ?? "").Replace(":", "").Replace(" ", "").ToUpperInvariant();
    }
    public static string Sha256(X509Certificate2 c) {
      using (var sha = SHA256.Create()) {
        return BitConverter.ToString(sha.ComputeHash(c.RawData)).Replace("-", ":");
      }
    }
    // Accept the connection only if the leaf certificate matches the pinned SHA-256 fingerprint.
    public static HttpClientHandler Create(string pinnedFingerprint) {
      string pin = Normalize(pinnedFingerprint);
      var h = new HttpClientHandler();
      h.ServerCertificateCustomValidationCallback = (msg, cert, chain, errors) =>
        cert != null && Normalize(Sha256(cert)) == pin;
      return h;
    }
  }
}
