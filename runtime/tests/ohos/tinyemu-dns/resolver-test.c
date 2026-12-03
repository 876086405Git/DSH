#include <arpa/inet.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <network/netmanager/net_connection.h>

extern uint64_t udp_curtime_ms;
int get_dns_addr(struct in_addr *address);

static int active_network = 1;
static int lookups;

int32_t OH_NetConn_GetDefaultNet(NetConn_NetHandle *handle)
{
    lookups++;
    handle->netId = active_network;
    return active_network ? 0 : -1;
}

int32_t OH_NetConn_GetConnectionProperties(NetConn_NetHandle *handle,
                                          NetConn_ConnectionProperties *properties)
{
    assert(handle->netId == active_network);
    if (active_network == 4)
        return -1;
    const char *servers[] = {"2001:db8::1", "invalid", "0.0.0.0", "224.0.0.1",
                             "255.255.255.255", active_network == 1 ? "192.0.2.53" : "198.51.100.53",
                             "203.0.113.53"};
    properties->dnsListSize = active_network == 3 ? 1 : (int)(sizeof(servers) / sizeof(servers[0]));
    for (int i = 0; i < properties->dnsListSize; i++)
        strcpy(properties->dnsList[i].address, servers[i]);
    return 0;
}

static void expect_server(const char *server)
{
    struct in_addr actual, expected;
    assert(inet_pton(AF_INET, server, &expected) == 1);
    assert(get_dns_addr(&actual) == 0);
    assert(actual.s_addr == expected.s_addr);
}

int main(void)
{
    struct in_addr unused;
    udp_curtime_ms = 100;
    expect_server("192.0.2.53");
    assert(lookups == 1);
    active_network = 2;
    udp_curtime_ms += 999;
    expect_server("192.0.2.53");
    assert(lookups == 1);
    udp_curtime_ms++;
    expect_server("198.51.100.53");
    assert(lookups == 2);
    for (int i = 0; i < 3; i++) {
        const int unavailable[] = {0, 3, 4};
        active_network = unavailable[i];
        udp_curtime_ms += 1000;
        assert(get_dns_addr(&unused) < 0);
        int previous_lookups = lookups;
        assert(get_dns_addr(&unused) < 0);
        assert(lookups == previous_lookups);
    }
    active_network = 1;
    udp_curtime_ms += 1000;
    expect_server("192.0.2.53");
    active_network = 2;
    udp_curtime_ms += UINT64_C(1) << 32;
    expect_server("198.51.100.53");
    puts("slirp resolver used the current default network, honored its cache, and recovered");
    return 0;
}
