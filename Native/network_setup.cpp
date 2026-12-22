#include "network_setup.hpp"

#include <fcntl.h>
#include <openssl/evp.h>
#include <openssl/pem.h>
#include <openssl/x509.h>
#include <unistd.h>

#include <filesystem>
#include <memory>
#include <span>

namespace dvb {

namespace {

constexpr long kCertificateSeconds = 100L * 365 * 24 * 3600;

struct Free {
    void operator()(EVP_PKEY* p) const { EVP_PKEY_free(p); }
    void operator()(X509* p) const { X509_free(p); }
    void operator()(BIO* p) const { BIO_free(p); }
};
using Key = std::unique_ptr<EVP_PKEY, Free>;
using Certificate = std::unique_ptr<X509, Free>;
using Memory = std::unique_ptr<BIO, Free>;

Key key_from(const std::string& pem) {
    Memory in(BIO_new_mem_buf(pem.data(), int(pem.size())));
    return Key(in ? PEM_read_bio_PrivateKey(in.get(), nullptr, nullptr, nullptr) : nullptr);
}

std::string text_of(BIO* out) {
    char* data = nullptr;
    const long size = BIO_get_mem_data(out, &data);
    return size > 0 ? std::string(data, size_t(size)) : std::string();
}

std::string certificate_for(EVP_PKEY* key) {
    Certificate certificate(X509_new());
    if (!certificate) return {};
    X509_set_version(certificate.get(), 2);
    ASN1_INTEGER_set(X509_get_serialNumber(certificate.get()), 1);
    X509_gmtime_adj(X509_getm_notBefore(certificate.get()), 0);
    X509_gmtime_adj(X509_getm_notAfter(certificate.get()), kCertificateSeconds);
    X509_set_pubkey(certificate.get(), key);
    X509_NAME* subject = X509_get_subject_name(certificate.get());
    X509_NAME_add_entry_by_txt(subject, "CN", MBSTRING_ASC, reinterpret_cast<const unsigned char*>("davinci-ipad"), -1, -1, 0);
    X509_set_issuer_name(certificate.get(), subject);
    Memory out(BIO_new(BIO_s_mem()));
    if (X509_sign(certificate.get(), key, EVP_sha256()) <= 0 || !out || PEM_write_bio_X509(out.get(), certificate.get()) != 1) return {};
    return text_of(out.get());
}

// Readable by this app's user alone, as it may hold the key.
bool write_private(const std::string& path, const std::string& text) {
    const int file = ::open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR);
    if (file < 0) return false;
    const bool written = ::write(file, text.data(), text.size()) == ssize_t(text.size());
    return ::close(file) == 0 && written;
}

} // namespace

std::string make_key() {
    Key key(EVP_EC_gen("P-256"));
    Memory out(BIO_new(BIO_s_mem()));
    if (!key || !out || PEM_write_bio_PrivateKey(out.get(), key.get(), nullptr, nullptr, 0, nullptr, nullptr) != 1) return {};
    return text_of(out.get());
}

std::string key_hash(const std::string& pem) {
    Key key = key_from(pem);
    unsigned char* der = nullptr;
    const int size = key ? i2d_PUBKEY(key.get(), &der) : 0;
    if (size <= 0) return {};
    std::string hash = dv::net::key_fingerprint(std::as_bytes(std::span(der, size_t(size))));
    OPENSSL_free(der);
    return hash;
}

bool write_identity(const std::string& pem, const std::string& dir, dv::net::QuicIdentity& into) {
    Key key = key_from(pem);
    const std::string certificate = key ? certificate_for(key.get()) : std::string();
    if (certificate.empty()) return false;
    std::error_code failed;
    std::filesystem::create_directories(dir, failed);
    into.key_file = dir + "/key.pem";
    into.certificate_file = dir + "/certificate.pem";
    return write_private(into.key_file, pem) && write_private(into.certificate_file, certificate);
}

dv::net::QueueLimits queue_limits() {
    constexpr size_t kMiB = size_t(1) << 20;
    dv::net::QueueLimits q;
    q.max_links = 64;
    q.max_send_unit_bytes = 1100;
    q.min_unit_cost = 256;
    q.max_events_per_round = 4;
    q.max_status_events = 256;
    q.data.records_per_link = 64;
    q.data.records_total = 1024;
    q.data.records_per_channel = 32;
    q.data.channels_per_kind = 64;
    q.data.bytes_per_channel = 4 * kMiB;
    q.data.bytes_per_link = 32 * kMiB;
    q.data.bytes_total = 256 * kMiB;
    q.data.chunks_per_link = 1024;
    q.data.chunk_bytes_per_link = 64 * kMiB;
    q.data.chunk_bytes_total = 512 * kMiB;
    q.events.records_per_link = 4096;
    q.events.records_total = 16384;
    q.events.bytes_per_link = kMiB;
    q.events.bytes_total = 16 * kMiB;
    q.events.chunks_per_link = 1024;
    q.events.chunk_bytes_per_link = 4 * kMiB;
    q.events.chunk_bytes_total = 64 * kMiB;
    return q;
}

} // namespace dvb
