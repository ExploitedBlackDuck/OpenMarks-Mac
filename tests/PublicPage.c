#include "../mac/PublicPage.h"
#include <arpa/inet.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
static int allowed(const char *text) {
    struct sockaddr_storage address = {0};
    if (strchr(text, ':')) {
        address.ss_family = AF_INET6;
        assert(inet_pton(AF_INET6, text, &((struct sockaddr_in6 *)&address)->sin6_addr) == 1);
    } else {
        address.ss_family = AF_INET;
        assert(inet_pton(AF_INET, text, &((struct sockaddr_in *)&address)->sin_addr) == 1);
    }
    return om_public_address((struct sockaddr *)&address);
}
int main(void) {
    const char *blocked[] = {"0.0.0.0","10.1.2.3","127.1.2.3","100.64.0.1","169.254.1.2",
      "172.31.0.1","192.168.2.1","192.0.2.1","198.18.0.1","203.0.113.5","224.0.0.1",
      "255.255.255.255","::","::1","::ffff:127.0.0.1","64:ff9b::a00:1","fe80::1","fc00::2",
      "ff00::1","2001:db8::1","2002:7f00:1::","3fff::1"};
    for (size_t i=0; i<sizeof(blocked)/sizeof(*blocked); i++) assert(!allowed(blocked[i]));
    assert(allowed("1.1.1.1") && allowed("2606:4700:4700::1111"));
    unsigned char body[32];
    size_t n=0;
    char type[256]={0}, location[4096]={0};
    assert(!om_page("https://127.0.0.1/",1,body,sizeof(body),&n,type,location));
    assert(!om_page("http://[::1]/",0,body,sizeof(body),&n,type,location));
    assert(!om_page("file:///invalid",0,body,sizeof(body),&n,type,location));
    puts("PASS public website address policy, loopback socket rejection and scheme limits");
}
