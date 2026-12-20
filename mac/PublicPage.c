#include "PublicPage.h"
#include <arpa/inet.h>
#include <curl/curl.h>
#include <pthread.h>
#include <string.h>

// Conservative subset of globally routable addresses. Exclude special-use,
// transition and mapped addresses, including translated private IPv4.
int om_public_address(const struct sockaddr *address) {
    if (address->sa_family == AF_INET) {
        uint32_t ip = ntohl(((const struct sockaddr_in *)address)->sin_addr.s_addr);
        unsigned a = ip >> 24, b = (ip >> 16) & 255, c = (ip >> 8) & 255;
        if (!a || a == 10 || a == 127 || a >= 224) return 0;
        if ((a == 100 && b >= 64 && b <= 127) || (a == 169 && b == 254) ||
            (a == 172 && b >= 16 && b <= 31)) return 0;
        if (a == 192 && (b == 168 || (b == 0 && (c == 0 || c == 2)) ||
            (b == 31 && c == 196) || (b == 52 && c == 193) ||
            (b == 88 && c == 99) || (b == 175 && c == 48))) return 0;
        if (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) return 0;
        return !(a == 203 && b == 0 && c == 113);
    }
    if (address->sa_family != AF_INET6) return 0;
    const struct sockaddr_in6 *v6 = (const struct sockaddr_in6 *)address;
    const unsigned char *p = v6->sin6_addr.s6_addr;
    if (v6->sin6_scope_id || (p[0] & 0xe0) != 0x20) return 0;
    if (p[0] == 0x20 && (p[1] == 2 || (p[1] == 1 &&
        (p[2] < 2 || (p[2] == 0x0d && p[3] == 0xb8))))) return 0;
    if (p[0] == 0x3f && p[1] == 0xff && (p[2] >> 4) == 0) return 0;
    return memcmp(p, "\x26\x20\x00\x4f\x80\x00", 6) != 0;
}

// Called for every actual connection candidate, including DNS retries.
static curl_socket_t checked_socket(void *ctx, curlsocktype purpose, struct curl_sockaddr *addr) {
    (void)ctx;
    if (purpose != CURLSOCKTYPE_IPCXN || addr->socktype != SOCK_STREAM ||
        !om_public_address(&addr->addr)) return CURL_SOCKET_BAD;
    return socket(addr->family, addr->socktype, addr->protocol);
}
struct sink { unsigned char *bytes; size_t used, capacity; };
static size_t collect(char *ptr, size_t size, size_t count, void *context) {
    struct sink *out = context;
    if (!size || count > (out->capacity - out->used) / size) return 0;
    size_t n = size * count;
    memcpy(out->bytes + out->used, ptr, n);
    out->used += n;
    return n;
}
static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLcode initialized = CURLE_FAILED_INIT;
static void start(void) { initialized = curl_global_init(CURL_GLOBAL_DEFAULT); }

int om_page(const char *url, int head, unsigned char *bytes, size_t capacity,
            size_t *length, char *mime, char *location) {
    if (pthread_once(&once, start) || initialized != CURLE_OK) return 0;
    CURL *handle = curl_easy_init();
    if (!handle) return 0;
    struct sink out = {bytes, 0, capacity};
    long status = 0;
    char *type = NULL, *next = NULL;
#define SET(name, value) if (curl_easy_setopt(handle, CURLOPT_##name, value) != CURLE_OK) goto end
    SET(URL, url);
    SET(PROTOCOLS_STR, "http,https");
    SET(DISALLOW_USERNAME_IN_URL, 1L);
    SET(PROXY, "");
    SET(FOLLOWLOCATION, 0L);
    SET(OPENSOCKETFUNCTION, checked_socket);
    SET(NOBODY, (long)head);
    SET(NOSIGNAL, 1L);
    SET(CONNECTTIMEOUT, 15L);
    SET(TIMEOUT, 60L);
    SET(SSL_VERIFYPEER, 1L);
    SET(SSL_VERIFYHOST, 2L);
    SET(USERAGENT, "OpenMarks/0.5.24");
    SET(WRITEFUNCTION, collect);
    SET(WRITEDATA, &out);
    if (curl_easy_perform(handle) != CURLE_OK) goto end;
    curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status);
    curl_easy_getinfo(handle, CURLINFO_CONTENT_TYPE, &type);
    curl_easy_getinfo(handle, CURLINFO_REDIRECT_URL, &next);
    if (type) strlcpy(mime, type, 256);
    if (next) strlcpy(location, next, 4096);
    *length = out.used;
end:
    curl_easy_cleanup(handle);
    return (int)status;
#undef SET
}
