#include <stddef.h>
#include <sys/socket.h>
int om_public_address(const struct sockaddr *address);
int om_page(const char *url, int head, unsigned char *bytes, size_t capacity,
            size_t *length, char *mime, char *location);
