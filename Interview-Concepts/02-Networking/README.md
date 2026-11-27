# Networking — Interview Concepts

**How to use:** Lead with the bold one-liner. Then walk through the explanation, drawing the packet path if you can. Rehearse the follow-up traps, because networking interviews almost always end in "...so what happens if X breaks?"

## Table of Contents
1. [Basics](#basics) — Q1–Q22
2. [Intermediate](#intermediate) — Q23–Q50
3. [Advanced / Tricky](#advanced--tricky) — Q51–Q73

---

## Basics

### Q1. Explain the OSI model.
**Level:** Basic

**OSI has 7 conceptual layers: Physical, Data Link, Network, Transport, Session, Presentation, Application. In practice we reason with L2 (MAC/Ethernet), L3 (IP), L4 (TCP/UDP) and L7 (HTTP, DNS, gRPC).**

| Layer | Name | Unit | Examples |
|---|---|---|---|
| 7 | Application | data | HTTP, DNS, SMTP, gRPC |
| 6 | Presentation | data | TLS (often placed here), encoding |
| 5 | Session | data | session setup (RPC) |
| 4 | Transport | segment/datagram | TCP, UDP, QUIC (over UDP) |
| 3 | Network | packet | IP, ICMP, routing |
| 2 | Data link | frame | Ethernet, ARP, VLAN, MAC |
| 1 | Physical | bits | cables, radio |

> **Follow-up trap:** "Which layer is TLS?" — It doesn't map cleanly. It sits between L4 and L7. Interviewers want you to say that, and that "L4 vs L7 load balancer" refers to whether the LB inspects TCP/UDP only or the HTTP content.

### Q2. OSI vs TCP/IP model?
**Level:** Basic

**TCP/IP is the practical 4-layer model: Link, Internet (IP), Transport (TCP/UDP), Application (which merges OSI 5–7).**

> **Follow-up trap:** "Where does ARP live?" — Between L2 and L3. It resolves IP addresses to MAC addresses on a local segment.

### Q3. TCP vs UDP?
**Level:** Basic

**TCP is connection-oriented, reliable, ordered and flow/congestion controlled. UDP is connectionless, best-effort, has low overhead and no ordering.**

| | TCP | UDP |
|---|---|---|
| Handshake | Yes (3-way) | No |
| Reliability | ACKs and retransmits | None |
| Ordering | Yes | No |
| Header | 20–60 bytes | 8 bytes |
| Uses | HTTP/1.1, HTTP/2, SSH, DBs | DNS, VoIP, video, QUIC/HTTP3, NTP, syslog |

> **Follow-up trap:** "DNS uses UDP. Does it ever use TCP?" — Yes. Responses over 512 bytes without EDNS or that get truncated (TC bit), zone transfers (AXFR) and DNS-over-TLS all use TCP port 53/853. Firewalls must allow TCP 53 too.

### Q4. Explain the TCP 3-way handshake.
**Level:** Basic

**Client sends SYN (seq=x) → server replies SYN-ACK (seq=y, ack=x+1) → client sends ACK (ack=y+1). Both sides have now agreed on initial sequence numbers and the connection is ESTABLISHED.**

The server keeps half-open connections in the SYN queue and completed ones in the accept queue (sized by `somaxconn` / the listen backlog).

> **Follow-up trap:** "What is a SYN flood and the mitigation?" — Attackers send SYNs and never ACK, filling the SYN queue. Mitigations are SYN cookies (`net.ipv4.tcp_syncookies=1`), rate limiting, and cloud DDoS protection (AWS Shield, Azure DDoS Protection).

### Q5. How is a TCP connection closed? What is TIME_WAIT?
**Level:** Basic

**It's a 4-way close: FIN → ACK, FIN → ACK. The side that closes first (the active closer) enters TIME_WAIT for 2×MSL (60s on Linux). That ensures late packets aren't misinterpreted by a new connection and that the final ACK can be retransmitted.**

A RST aborts immediately, for example on a connection to a closed port or an app crash.

> **Follow-up trap:** "Lots of CLOSE_WAIT on your server — whose bug?" — Yours. CLOSE_WAIT means the peer closed but **your app never called close()**, which is an fd/connection leak. TIME_WAIT is normal.

### Q6. What is an IP address? IPv4 vs IPv6?
**Level:** Basic

**An IP address identifies an interface at L3. IPv4 is 32-bit (about 4.3B addresses, dotted decimal). IPv6 is 128-bit (hex, e.g. `2001:db8::1`). IPv6 has no NAT by design, uses SLAAC/DHCPv6, and replaces ARP with NDP.**

> **Follow-up trap:** "Why do clouds now charge for public IPv4?" — AWS has charged per public IPv4 since 2024. Scarcity is pushing IPv6/dual-stack VPCs and egress-only internet gateways.

### Q7. What are private IP ranges (RFC 1918)?
**Level:** Basic

**10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16. They are not routable on the internet and need NAT to reach it.**

Also know 100.64.0.0/10 (carrier-grade NAT, often used as an extra pod CIDR in EKS custom networking), 169.254.0.0/16 (link-local, e.g. the cloud metadata service at 169.254.169.254) and 127.0.0.0/8 (loopback).

> **Follow-up trap:** "Is 172.32.0.1 private?" — No. 172.16/12 covers only 172.16.0.0–172.31.255.255.

### Q8. What is a subnet mask and CIDR notation?
**Level:** Basic

**CIDR `/n` means the first n bits are the network part. The remaining bits address hosts. /24 = 255.255.255.0 = 256 addresses.**

Quick math: the addresses in a /n are 2^(32−n).

| CIDR | Mask | Addresses |
|---|---|---|
| /16 | 255.255.0.0 | 65,536 |
| /20 | 255.255.240.0 | 4,096 |
| /24 | 255.255.255.0 | 256 |
| /26 | 255.255.255.192 | 64 |
| /28 | 255.255.255.240 | 16 |
| /32 | 255.255.255.255 | 1 (single host) |

> **Follow-up trap:** "How many usable hosts in a /24 on AWS?" — 251. AWS reserves 5 per subnet: network, .1 router, .2 DNS, .3 future use, and broadcast. Azure also reserves 5. Classic networking reserves 2 (network and broadcast), giving 254.

### Q9. What is a default gateway?
**Level:** Basic

**It's the router the host sends packets to when the destination isn't on a directly connected network, i.e. the `0.0.0.0/0` route.**

```bash
ip route show       # default via 10.0.1.1 dev eth0
ip route get 8.8.8.8
```

> **Follow-up trap:** "Two default routes?" — The lowest metric wins, and asymmetric routing can break stateful firewalls. Use policy routing for multi-homing.

### Q10. What is ARP?
**Level:** Basic

**ARP maps an IPv4 address to a MAC address on the local L2 segment. It broadcasts "who has 10.0.0.5?" and the owner replies with its MAC. Results are cached.**

`ip neigh show`. Gratuitous ARP is used for failover (a VIP moving between hosts).

> **Follow-up trap:** "Does ARP work across subnets?" — No. For remote destinations the host ARPs for the **gateway's** MAC. Cloud VPCs don't do real broadcast at all, because the SDN answers ARP. That is why keepalived VIP failover doesn't work in AWS without API calls.

### Q11. What is DNS?
**Level:** Basic

**DNS is the distributed, hierarchical system that maps names to records (IPs, mail servers, aliases). It uses UDP/TCP port 53.**

> **Follow-up trap:** "Is DNS a single point of failure for your app?" — Often yes. Cache appropriately, use multiple resolvers, monitor resolution latency, and understand TTLs during failover.

### Q12. Common DNS record types?
**Level:** Basic

| Record | Purpose |
|---|---|
| A / AAAA | Name → IPv4 / IPv6 |
| CNAME | Alias to another name (not allowed at zone apex) |
| ALIAS / ANAME / Route 53 Alias / Azure alias | Apex-capable alias to cloud resources (ELB, CloudFront, Front Door) |
| MX | Mail servers (with priority) |
| TXT | Arbitrary text: SPF, DKIM, domain verification, ACME challenges |
| NS | Authoritative nameservers for a zone |
| SOA | Zone authority: serial, refresh, negative TTL |
| PTR | Reverse lookup IP → name |
| SRV | Service location (host + port), e.g. `_sip._tcp` |
| CAA | Which CAs may issue certificates for the domain |

**A/AAAA map names to IPs, CNAME aliases a name, MX handles mail, TXT is used for verification, NS/SOA define authority, PTR does reverse lookups and CAA restricts certificate issuers.**

> **Follow-up trap:** "Why can't you CNAME `example.com` to your ALB?" — The apex must have SOA and NS records, and a CNAME can't coexist with other records. Use a Route 53 Alias A record or an Azure alias record.

### Q13. What is TTL in DNS?
**Level:** Basic

**TTL is how long resolvers may cache a record, in seconds. Low TTL means faster changes but more queries. High TTL means more resilience and less load.**

Migration playbook: lower the TTL (e.g. to 60s) **at least one old-TTL period before** the cutover, switch, then raise it again.

> **Follow-up trap:** "You lowered the TTL and switched immediately, but users still hit the old IP." — Resolvers cached the record with the **old** TTL. Some clients (the JVM and some proxies) also cache longer than the TTL.

### Q14. What is HTTP? Common methods and status codes?
**Level:** Basic

**HTTP is a stateless request/response application protocol. Methods: GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS. Status classes: 1xx info, 2xx success, 3xx redirect, 4xx client error, 5xx server error.**

Know these: 200, 201, 204, 301 (permanent), 302/307 (temporary; 307 keeps the method), 304 (not modified), 400, 401 (not authenticated), 403 (authenticated but forbidden), 404, 405, 408, 409, 429 (rate limited), 500, 502 (bad gateway: the proxy got an invalid or no response from upstream), 503 (unavailable/overloaded), 504 (gateway timeout: upstream too slow).

> **Follow-up trap:** "502 vs 504 from an ALB/Ingress?" — 502: the upstream refused or reset the connection, or returned a malformed response. Typical causes are app crashes, keep-alive timeout mismatches, or a wrong target port. 504: the upstream didn't answer within the LB timeout.

### Q15. What are idempotent and safe HTTP methods?
**Level:** Basic

**Safe = no state change (GET, HEAD, OPTIONS). Idempotent = repeating the request gives the same result (GET, PUT, DELETE, HEAD). POST is neither, and PATCH is not guaranteed to be idempotent.**

> **Follow-up trap:** "Why does this matter for retries in a service mesh?" — Automatic retries are only safe on idempotent requests. Retrying a POST payment can double-charge. Use idempotency keys.

### Q16. Well-known ports you should know?
**Level:** Basic

| Port | Service |
|---|---|
| 22 | SSH |
| 25 / 587 / 465 | SMTP / submission / SMTPS |
| 53 | DNS |
| 80 / 443 | HTTP / HTTPS |
| 123/udp | NTP |
| 389 / 636 | LDAP / LDAPS |
| 3306 | MySQL |
| 5432 | PostgreSQL |
| 6379 | Redis |
| 27017 | MongoDB |
| 9092 | Kafka |
| 2379-2380 | etcd |
| 6443 | Kubernetes API |
| 10250 | kubelet |
| 30000–32767 | K8s NodePort range |
| 3389 | RDP |
| 9090 / 3000 | Prometheus / Grafana |

**Ports 0–1023 are well-known (privileged on Linux), 1024–49151 are registered, and 49152–65535 are dynamic/ephemeral (Linux defaults to 32768–60999).**

> **Follow-up trap:** "Why can't a non-root process bind to port 80?" — Ports below 1024 need `CAP_NET_BIND_SERVICE` (or `net.ipv4.ip_unprivileged_port_start` lowered). Containers typically listen on 8080.

### Q17. What is NAT? SNAT vs DNAT?
**Level:** Basic

**NAT rewrites IP addresses and ports as packets pass. SNAT rewrites the source (private hosts reaching the internet). DNAT rewrites the destination (port forwarding or load balancing to an internal host). PAT/masquerade maps many private IPs to one public IP using ports.**

Cloud: an AWS NAT Gateway or Azure NAT Gateway provides outbound SNAT for private subnets. An Internet Gateway does 1:1 NAT for instances with public IPs.

> **Follow-up trap:** "Private EC2 can't reach the internet." — Check that the route table has `0.0.0.0/0 → NAT GW`, the NAT GW is in a **public** subnet whose route goes to the IGW, plus SG egress, NACLs (ephemeral return ports) and DNS.

### Q18. What is a firewall? Stateful vs stateless?
**Level:** Basic

**A firewall filters traffic by rules. **Stateful** firewalls track connections, so return traffic is allowed automatically. **Stateless** firewalls evaluate every packet independently, so you must explicitly allow return traffic (usually the ephemeral port range).**

| | AWS Security Group | AWS NACL | Azure NSG |
|---|---|---|---|
| Stateful | Yes | No | Yes |
| Rules | Allow only | Allow + deny, ordered by number | Allow + deny, by priority |
| Scope | ENI | Subnet | Subnet and/or NIC |

> **Follow-up trap:** "You opened 443 inbound on a NACL but responses fail." — The NACL is stateless. Allow outbound 1024–65535 for the responses (and vice versa for outbound calls).

### Q19. What is a proxy vs a reverse proxy?
**Level:** Basic

**A forward proxy acts on behalf of **clients** (corporate egress filtering, caching, hiding client IPs). A reverse proxy acts on behalf of **servers** (TLS termination, load balancing, caching, WAF, routing). Examples: NGINX, Envoy, HAProxy, ALB, Azure App Gateway.**

> **Follow-up trap:** "How does the backend know the real client IP behind a reverse proxy?" — From the `X-Forwarded-For` / `Forwarded` header (L7) or PROXY protocol (L4). Trust it only from known proxies, because clients can spoof XFF.

### Q20. What is a load balancer? Common algorithms?
**Level:** Basic

**An LB distributes traffic across healthy backends. Algorithms: round robin, weighted, least connections, least response time, IP/consistent hash (stickiness), random-two-choices.**

Health checks remove bad targets. Connection draining (deregistration delay) lets in-flight requests finish.

> **Follow-up trap:** "Sticky sessions — good idea?" — Avoid them where possible. They cause uneven load and lost sessions when a node dies. Externalise session state to Redis or use JWTs.

### Q21. What is a VPN? Site-to-site vs client VPN?
**Level:** Basic

**A VPN creates an encrypted tunnel over an untrusted network. Site-to-site connects networks (IPsec between on-prem and a cloud VPN gateway). Client/remote access connects individual users (OpenVPN, WireGuard, AWS Client VPN, Azure P2S).**

> **Follow-up trap:** "VPN vs Direct Connect / ExpressRoute?" — VPN goes over the internet: cheap, quick, variable latency, around 1.25 Gbps per AWS tunnel. DX/ER are private dedicated links with consistent latency and higher bandwidth, but they are **not encrypted by default** (use MACsec or IPsec over them).

### Q22. What is ICMP? Why does ping fail but HTTP work?
**Level:** Basic

**ICMP carries control and error messages: echo (ping), destination unreachable, time exceeded (used by traceroute), fragmentation needed (PMTUD).**

Ping failing while HTTP works is common: security groups, NSGs and many hosts block ICMP echo. Use `curl -v` or `nc -zv host 443` to test the actual port.

> **Follow-up trap:** "Is it safe to block all ICMP?" — No. Blocking "fragmentation needed" (type 3 code 4) breaks Path MTU Discovery, causing hangs on large packets (the "black hole").

---

## Intermediate

### Q23. Walk through DNS resolution end to end.
**Level:** Intermediate

**App → stub resolver (checks `/etc/hosts` and its local cache) → recursive resolver (ISP, 8.8.8.8, VPC resolver) → if not cached: root servers → TLD servers (`.com`) → the domain's authoritative nameservers → answer cached at each step per TTL → returned to the app.**

```
www.example.com?
 stub -> recursive (cache miss)
   recursive -> root "."           : "ask .com NS a.gtld-servers.net"
   recursive -> .com TLD           : "ask example.com NS ns1.example.net"
   recursive -> authoritative      : "www.example.com A 93.184.215.14 TTL 300"
 recursive caches -> stub -> app
```

```bash
dig +trace www.example.com
dig @8.8.8.8 www.example.com A +short
```

> **Follow-up trap:** "Recursive vs iterative queries?" — The client sends a recursive query ("give me the final answer"). The resolver performs iterative queries against root, TLD and authoritative servers, each giving a referral.

### Q24. What is negative caching in DNS?
**Level:** Intermediate

**NXDOMAIN (name doesn't exist) responses are cached too, for the SOA's minimum/negative TTL. If you query a name before creating it, clients keep getting NXDOMAIN for that period.**

> **Follow-up trap:** "You created the record but `dig` from your laptop still says NXDOMAIN." — Negative caching at your resolver. Query the authoritative server directly with `dig @ns1... name` to confirm the record exists.

### Q25. What is split-horizon DNS / private hosted zones?
**Level:** Intermediate

**The same name resolves differently depending on where the query comes from: internal clients get private IPs, external clients get public IPs. On AWS: Route 53 private hosted zones associated with VPCs. On Azure: Private DNS zones linked to VNets.**

It is crucial for **Private Endpoints / PrivateLink**: `mystorage.blob.core.windows.net` → CNAME `privatelink.blob...` → private IP, but only if the Private DNS zone is linked to the VNet.

> **Follow-up trap:** "Private endpoint created, but the app still resolves the public IP." — The Private DNS zone isn't linked to that VNet, or on-prem/custom DNS doesn't forward to Azure DNS (168.63.129.16) or a Private Resolver / Route 53 Resolver inbound endpoint.

### Q26. Use `dig` effectively.
**Level:** Intermediate

```bash
dig example.com                  # A record, full output
dig example.com MX +short
dig -x 8.8.8.8                   # reverse
dig @1.1.1.1 example.com         # specific resolver
dig +trace example.com           # follow delegation from root
dig example.com NS; dig example.com SOA
dig +norecurse @ns1.example.com example.com   # ask authoritative directly
nslookup example.com; host example.com
```

**`dig` queries DNS directly and shows the answer, authority, TTL, flags (`aa` = authoritative, `tc` = truncated) and the status (NOERROR, NXDOMAIN, SERVFAIL).**

> **Follow-up trap:** "SERVFAIL vs NXDOMAIN?" — NXDOMAIN means the name definitively doesn't exist. SERVFAIL means the resolver failed: DNSSEC validation failure, unreachable authoritative servers or a lame delegation.

### Q27. HTTP/1.1 vs HTTP/2 vs HTTP/3.
**Level:** Intermediate

**HTTP/1.1 is text-based with one request at a time per connection (head-of-line blocking, so browsers open about 6 connections). HTTP/2 is binary with multiplexed streams over one TCP connection plus HPACK header compression. HTTP/3 runs over QUIC (UDP), which removes TCP-level head-of-line blocking and offers 0-RTT/1-RTT setup and connection migration.**

| | HTTP/1.1 | HTTP/2 | HTTP/3 |
|---|---|---|---|
| Transport | TCP | TCP | QUIC over UDP |
| Format | Text | Binary frames | Binary frames |
| Multiplexing | No (pipelining is broken) | Yes | Yes, independent streams |
| HOL blocking | App + TCP | TCP-level only | None at transport |
| Header compression | No | HPACK | QPACK |
| TLS | Optional | Effectively required by browsers | Built-in (TLS 1.3) |

> **Follow-up trap:** "Why does gRPC need HTTP/2, and what does that mean for load balancing?" — gRPC uses long-lived multiplexed HTTP/2 connections. An L4 LB pins all RPCs from one connection to one backend, causing imbalance. You need L7 (per-request) balancing: Envoy/Istio, a gRPC-aware ALB target group, or client-side LB.

### Q28. What is TLS and what does it give you?
**Level:** Intermediate

**TLS provides confidentiality (encryption), integrity (MAC/AEAD) and authentication (the server proves its identity with a certificate, and optionally the client with mTLS).**

Current versions: TLS 1.2 and 1.3. TLS 1.0/1.1 are deprecated. SSL is long dead, though the name persists.

> **Follow-up trap:** "Does HTTPS hide the domain you visit?" — Not fully. The SNI is sent in clear text unless ECH (Encrypted Client Hello) is used, and DNS may leak it too. Paths and headers are encrypted.

### Q29. Walk through the TLS 1.3 handshake.
**Level:** Intermediate

**1-RTT: ClientHello (supported ciphers, key share, SNI, ALPN) → ServerHello (chosen cipher, key share) + encrypted {Certificate, CertificateVerify, Finished} → client verifies the cert chain and signature, sends Finished → application data. Keys come from ECDHE, which gives forward secrecy.**

TLS 1.2 needed 2 RTTs and allowed static RSA key exchange (no forward secrecy). TLS 1.3 removed weak ciphers and RSA key exchange and supports 0-RTT resumption (replay risk, so only for idempotent requests).

```bash
openssl s_client -connect example.com:443 -servername example.com -tls1_3
curl -vI https://example.com
```

> **Follow-up trap:** "What is forward secrecy?" — Session keys come from ephemeral DH. Stealing the server's private key later doesn't decrypt previously recorded traffic.

### Q30. How does certificate validation / the chain of trust work?
**Level:** Intermediate

**The server sends its leaf certificate plus intermediates. The client builds a chain up to a **root CA in its trust store**, verifies each signature, then checks validity dates, hostname (SAN), key usage and revocation (OCSP/CRL).**

```
Leaf (api.example.com)  <- signed by
Intermediate CA         <- signed by
Root CA (in OS/browser trust store, self-signed)
```

```bash
openssl s_client -connect api.example.com:443 -showcerts </dev/null
openssl x509 -in cert.pem -noout -text | grep -A1 "Subject Alternative Name"
openssl x509 -in cert.pem -noout -dates
```

> **Follow-up trap:** "Works in the browser but `curl`/Java fails with 'unable to get local issuer certificate'." — The server isn't sending the **intermediate**. Browsers often fetch it themselves (AIA chasing) or have it cached, but curl and Java don't. Fix by serving the full chain (`fullchain.pem`).

### Q31. What is SNI and why does it matter?
**Level:** Intermediate

**Server Name Indication is a ClientHello extension carrying the requested hostname, so one IP can serve many TLS certificates. Ingress controllers and LBs route on it.**

> **Follow-up trap:** "`openssl s_client` gets the wrong cert." — You didn't pass `-servername host`, so the server returned its default cert.

### Q32. What is mTLS?
**Level:** Intermediate

**In mutual TLS both sides present certificates, so the server authenticates the client too. It is used for service-to-service zero-trust (Istio/Linkerd auto-mTLS between sidecars) and B2B APIs.**

Istio: `PeerAuthentication` with `mode: STRICT` rejects plaintext. Istiod issues SPIFFE identities (`spiffe://cluster.local/ns/x/sa/y`) and rotates them automatically.

> **Follow-up trap:** "You enabled STRICT mTLS and calls from a pod without a sidecar fail." — It sends plaintext. Use PERMISSIVE during migration, or inject the sidecar / enrol it in ambient mode.

### Q33. Certificate formats and common operations?
**Level:** Intermediate

**PEM (base64, `-----BEGIN-----`), DER (binary), PKCS#12/PFX (bundle of cert + key + chain, password-protected, common on Windows/Azure), JKS (Java).**

```bash
openssl req -new -newkey rsa:2048 -nodes -keyout key.pem -out csr.pem -subj "/CN=api.example.com"
openssl pkcs12 -export -in cert.pem -inkey key.pem -certfile chain.pem -out bundle.pfx
openssl x509 -noout -modulus -in cert.pem | md5sum; openssl rsa -noout -modulus -in key.pem | md5sum  # key matches cert?
```

> **Follow-up trap:** "How do you avoid expiry outages?" — Automate with ACME (cert-manager + Let's Encrypt, ACM, or Key Vault auto-renewal) and alert on expiry (e.g. a blackbox exporter `probe_ssl_earliest_cert_expiry` alert at 21 days).

### Q34. CIDR worked example: split 10.0.0.0/16 for a VPC.
**Level:** Intermediate

**Pick the subnet size from the host requirement, then carve sequential blocks. A /16 splits into 256 /24s or 16 /20s.**

Requirement: 3 AZs × (public, private-app, private-data), with app subnets large enough for EKS pods (VPC CNI gives each pod a VPC IP).

| Subnet | CIDR | Addresses |
|---|---|---|
| public-a/b/c | 10.0.0.0/24, 10.0.1.0/24, 10.0.2.0/24 | 256 each |
| app-a | 10.0.16.0/20 | 4,096 |
| app-b | 10.0.32.0/20 | 4,096 |
| app-c | 10.0.48.0/20 | 4,096 |
| data-a/b/c | 10.0.64.0/24, .65.0/24, .66.0/24 | 256 each |

Check: 10.0.16.0/20 covers 10.0.16.0–10.0.31.255 (16 × 256).

> **Follow-up trap:** "Why not make the VPC /24 to save space?" — EKS with VPC CNI eats IPs fast (pods, plus warm IPs per node). Running out forces painful re-IP or secondary CIDRs (100.64/10) and prefix delegation. Also avoid overlap with on-prem and other VPCs you'll ever peer with.

### Q35. Subnetting example: what network does 192.168.10.77/27 belong to?
**Level:** Intermediate

**A /27 is a block of 32 addresses (mask 255.255.255.224). 77 ÷ 32 = 2 rem 13, so the block starts at 64: network 192.168.10.64, usable .65–.94, broadcast .95.**

Method: block size = 256 − last mask octet (256 − 224 = 32). Find the largest multiple of the block size ≤ the host octet.

More examples:
- `10.1.5.200/22`: block size 4 in the third octet. 5 → network 10.1.4.0, range 10.1.4.0–10.1.7.255.
- `172.16.0.0/12` contains 172.16–172.31.

> **Follow-up trap:** "Do 10.0.0.0/16 and 10.0.128.0/17 overlap?" — Yes. The /17 is inside the /16. Overlapping CIDRs block VPC peering or Transit Gateway routing (no overlapping routes).

### Q36. How do you split a /24 into 4 subnets? Into subnets of 50 hosts?
**Level:** Intermediate

**4 subnets need 2 extra bits → /26 each: .0/26, .64/26, .128/26, .192/26 (64 addresses, 62 usable classically, 59 on AWS). For 50 hosts you need 2^6 = 64 ≥ 50 + reserved, so also /26.**

> **Follow-up trap:** "Need 60 hosts on AWS?" — A /26 gives 64 − 5 = 59. Not enough. Use a /25.

### Q37. L4 vs L7 load balancer?
**Level:** Intermediate

**An L4 LB forwards TCP/UDP connections based on IP/port without looking inside: very fast, preserves client IP options, protocol-agnostic. An L7 LB terminates HTTP(S) and routes on host, path, headers or cookies. It can do TLS termination, WAF, retries and per-request balancing.**

| | L4 | L7 |
|---|---|---|
| AWS | NLB | ALB |
| Azure | Azure Load Balancer | Application Gateway, Front Door (global) |
| K8s | Service type LoadBalancer | Ingress / Gateway API |
| Sees | IP, port | URL, headers, cookies |
| TLS | Pass-through (or NLB TLS listener) | Terminates |
| Static IP | Yes (NLB EIP) | No (ALB is DNS-based) |

> **Follow-up trap:** "A client needs to whitelist static IPs but you need path routing." — Put an NLB (static EIPs) in front of an ALB (ALB-type target group), or use Global Accelerator. On Azure, use Front Door or App Gateway with a static public IP.

### Q38. What is connection draining / deregistration delay, and why do deploys cause 502s?
**Level:** Intermediate

**When a target is removed, the LB stops sending new requests but lets in-flight ones finish for N seconds. 502s happen when pods die before the LB stops routing to them, or when keep-alive timeouts are mismatched.**

Fixes in K8s: a `preStop` sleep (e.g. 10–15s) so endpoints and LB deregistration propagate before SIGTERM. Handle SIGTERM gracefully. Set the app's keep-alive timeout **greater than** the LB idle timeout (ALB default 60s).

> **Follow-up trap:** "Why must the backend's keep-alive be longer than the LB's?" — Otherwise the backend closes an idle connection at the moment the LB reuses it, and the LB gets a reset, giving an intermittent 502.

### Q39. Use curl for debugging.
**Level:** Intermediate

```bash
curl -v https://api.example.com/health                 # headers + TLS details
curl -sS -o /dev/null -w "%{http_code} dns=%{time_namelookup} connect=%{time_connect} tls=%{time_appconnect} ttfb=%{time_starttransfer} total=%{time_total}\n" https://x
curl --resolve api.example.com:443:10.0.1.20 https://api.example.com   # bypass DNS, keep SNI
curl -H "Host: app.example.com" http://<lb-ip>/          # test vhost routing
curl -k                                                  # skip cert verify (diagnosis only)
curl --http2 / --http3 ; curl -x http://proxy:3128 https://x
curl -X POST -H 'Content-Type: application/json' -d '{"a":1}' https://x
```

**`curl -v` shows DNS, connect, TLS and HTTP exchanges. `-w` timing variables pinpoint which phase is slow.**

> **Follow-up trap:** "`time_connect` is fast but `time_starttransfer` is 5s." — The network is fine. The server or app (or its dependencies) is slow.

### Q40. traceroute / mtr — how do they work?
**Level:** Intermediate

**traceroute sends packets with increasing TTL. Each router that decrements TTL to 0 returns ICMP Time Exceeded, revealing the hop. mtr combines traceroute and ping continuously, showing per-hop loss and latency.**

```bash
traceroute -T -p 443 example.com    # TCP SYN probes (pass firewalls)
mtr -rwzc 100 example.com
```

> **Follow-up trap:** "An intermediate hop shows 100% loss but the destination is fine." — That router rate-limits or deprioritises ICMP generation. That's not real loss. Only loss that **persists to the final hop** matters.

### Q41. Use `ss` / `netstat`.
**Level:** Intermediate

```bash
ss -tulpn                    # listening tcp/udp with process
ss -tan state established | wc -l
ss -tan state time-wait | wc -l
ss -s                        # summary
ss -ti dst 10.0.1.5          # TCP internals: rtt, cwnd, retrans
netstat -anp                 # legacy equivalent
```

**`ss` (iproute2) is the modern, faster replacement for netstat. It shows sockets, their states, owning processes and TCP internals.**

> **Follow-up trap:** "App listens on `127.0.0.1:8080` and the container port mapping doesn't work." — It's bound to loopback inside the container. Bind to `0.0.0.0`.

### Q42. Use tcpdump.
**Level:** Intermediate

```bash
tcpdump -i any -nn port 443
tcpdump -i eth0 -nn host 10.0.1.5 and tcp port 5432
tcpdump -i any -nn 'tcp[tcpflags] & (tcp-syn|tcp-rst) != 0'   # SYNs and RSTs
tcpdump -i any -nn -w cap.pcap -c 10000; # open in Wireshark
tcpdump -A -s0 port 80        # print payload (HTTP plaintext)
```

**tcpdump captures packets matching BPF filters. Use `-nn` to skip name/port resolution and `-w` to save a pcap for Wireshark.**

> **Follow-up trap:** "What does it mean if you see SYN sent, then retransmitted SYNs with no reply?" — Packets are being dropped silently: a security group, NSG, NACL or host firewall dropping, or no route back. A **RST** instead means the host is reachable but nothing listens on that port (or a firewall rejected it).

### Q43. "Connection refused" vs "connection timed out" vs "no route to host"?
**Level:** Intermediate

**Refused = a RST came back: the host is reachable but nothing listens on that port. Timed out = no response at all: a firewall dropping packets, a wrong IP or a routing black hole. No route to host = an ICMP unreachable or no local route (or a REJECT rule).**

> **Follow-up trap:** "On AWS, a security group blocking traffic gives which one?" — Timeout. SGs drop silently, they never RST.

### Q44. What is MTU and MSS? What is an MTU problem?
**Level:** Intermediate

**MTU is the max L3 packet size on a link (Ethernet 1500; AWS supports 9001 jumbo frames inside a VPC). MSS is the max TCP payload (MTU − 40). When a path has a smaller MTU (VPN, overlay networks like VXLAN/Geneve) and PMTUD is broken, large packets are silently dropped.**

Symptoms: SSH connects but hangs on `ls` of a big directory. TLS handshakes hang (the cert is large). Small requests work and big ones don't.

```bash
ping -M do -s 1472 host     # 1472 + 28 = 1500; lower until it works
ip link show eth0
```

> **Follow-up trap:** "Pod-to-pod across nodes hangs only on large responses with Calico VXLAN." — The overlay adds a 50-byte header. The pod MTU must be 1450 (or node MTU − overhead). Fix MTU in the CNI config or use MSS clamping.

### Q45. What happens when you type `https://www.example.com` in a browser?
**Level:** Intermediate

**URL parse → HSTS check → DNS resolution (browser cache → OS → resolver → recursive lookup) → TCP 3-way handshake to the IP:443 (or QUIC for HTTP/3) → TLS handshake (SNI, cert validation, key exchange, ALPN picks h2) → HTTP GET → through CDN/LB/reverse proxy to the app → response → browser parses HTML, fetches subresources, renders.**

DevOps depth to add:
1. DNS may return a CDN edge (CloudFront/Front Door) via CNAME/Alias. GeoDNS/latency routing picks the region.
2. The CDN edge serves from cache or goes to the origin (ALB/App Gateway).
3. ALB → target group → (K8s) Ingress controller / Gateway → Service → kube-proxy/eBPF → pod IP.
4. App → its dependencies (cache, DB). Response headers carry cache-control, cookies, HSTS.
5. TCP keep-alive / HTTP/2 connection reuse for later requests.

> **Follow-up trap:** "Where can it fail, and how do you tell which hop?" — DNS (`dig`), TCP (`nc -zv`, timeouts), TLS (`openssl s_client`, cert errors), HTTP (`curl -v` status codes: 502/504 at the LB vs 500 from the app). Check LB access logs, ingress logs and app logs, and correlate with a request ID / trace ID.

### Q46. What is a CDN and how does caching work?
**Level:** Intermediate

**A CDN caches content at edge locations close to users, reducing latency and origin load. Caching is controlled by `Cache-Control` (max-age, s-maxage, no-store, private), ETag/Last-Modified for revalidation, and cache keys (path + chosen headers/query/cookies).**

> **Follow-up trap:** "Users get stale JS after a deploy." — Use content-hashed filenames (`app.3f9a.js`) with long max-age, give `index.html` a short or no cache, or invalidate (CloudFront invalidation / Front Door purge). Invalidations cost money and time, so hashing is better.

### Q47. What are VPC peering, Transit Gateway and Azure VNet peering / Virtual WAN?
**Level:** Intermediate

**Peering connects two networks privately but is **non-transitive** (A↔B and B↔C does not give A↔C). AWS Transit Gateway and Azure Virtual WAN (or hub-spoke with an NVA/Azure Firewall) provide hub-and-spoke transitive routing at scale.**

> **Follow-up trap:** "Peering is up but traffic fails." — Route tables on **both** sides, SG/NSG rules referencing the peer CIDR, overlapping CIDRs, and DNS resolution of private names across the peering.

### Q48. What are PrivateLink / Private Endpoints vs service endpoints?
**Level:** Intermediate

**Private Endpoint (Azure) / Interface Endpoint (AWS PrivateLink) puts a private IP for a PaaS service inside your VNet/VPC, so traffic never touches the public endpoint. Azure Service Endpoints / AWS Gateway Endpoints (S3/DynamoDB) keep the public endpoint but route via the backbone, with source identity for firewall rules.**

> **Follow-up trap:** "Which is better for data exfiltration control?" — Private endpoints, plus disabling public network access on the resource. Combine with endpoint policies.

### Q49. What is a bastion host and what are modern alternatives?
**Level:** Intermediate

**A bastion is a hardened jump box in a public subnet for SSH/RDP into private hosts. Modern alternatives with no inbound ports: AWS SSM Session Manager, EC2 Instance Connect Endpoint, Azure Bastion (managed), and identity-aware proxies (Teleport, Boundary).**

> **Follow-up trap:** "Why are SSM/Azure Bastion better?" — No public port 22, IAM/Entra auth, session logging and auditing, no SSH key sprawl.

### Q50. What is anycast?
**Level:** Intermediate

**The same IP is announced from many locations via BGP, and routing sends you to the "nearest" one. It is used by DNS root servers, public resolvers (1.1.1.1, 8.8.8.8), CDNs and Global Accelerator.**

> **Follow-up trap:** "Why is anycast tricky for TCP?" — A route change mid-connection could send packets to a different site. In practice routes are stable enough, and providers handle it.

---

## Advanced / Tricky

### Q51. How does Kubernetes networking work at a high level?
**Level:** Advanced

**Every pod gets its own IP. All pods can reach all pods without NAT (the K8s network model). The CNI plugin implements this (VPC CNI, Azure CNI, Calico, Cilium). Services provide a stable virtual IP / DNS name, which kube-proxy (iptables/IPVS) or eBPF translates to pod endpoints.**

- ClusterIP → virtual IP, DNAT to a pod. NodePort → a port on every node. LoadBalancer → cloud LB → NodePort or directly to pod IPs (AWS LB Controller IP mode).
- DNS: CoreDNS gives `svc.ns.svc.cluster.local`.

> **Follow-up trap:** "Can you ping a ClusterIP?" — Usually not. It's a virtual IP that exists only as iptables/IPVS rules for the specific ports, so ICMP isn't handled (IPVS mode may answer). Test with `curl`/`nc` on the port.

### Q52. Pod A can't reach Pod B — how do you debug it?
**Level:** Advanced

**Go layer by layer: DNS → Service/Endpoints → pod readiness → NetworkPolicy → CNI/node routing → security groups/NSGs → app listening on the right interface and port.**

```bash
kubectl exec -it a -- nslookup b.ns.svc.cluster.local
kubectl get svc b -o wide; kubectl get endpointslices -l kubernetes.io/service-name=b
kubectl get pod -l app=b -o wide          # Ready? IPs?
kubectl exec -it a -- curl -sv http://<podB-IP>:8080   # bypass Service
kubectl get networkpolicy -A
kubectl debug -it a --image=nicolaka/netshoot --target=a
```

- No endpoints → the selector doesn't match labels, or the pods aren't Ready.
- Pod IP works but the Service doesn't → wrong `targetPort` or kube-proxy issues.
- Pod IP fails → NetworkPolicy, CNI, node SG (cross-node), or the app bound to 127.0.0.1.

> **Follow-up trap:** "Works on the same node, fails across nodes." — CNI overlay or routing problem, node security groups blocking pod CIDR/VXLAN (UDP 4789) or BGP (TCP 179), or an MTU mismatch.

### Q53. DNS is slow or fails intermittently in Kubernetes pods. Why?
**Level:** Advanced

**Common causes: `ndots:5` making every external lookup try 4–5 search domains first, the conntrack race on UDP for parallel A/AAAA queries (the classic 5s timeout), CoreDNS under-scaled or throttled, or hitting cloud DNS limits (AWS VPC resolver: 1024 packets/s per ENI).**

```
# /etc/resolv.conf in pod
search ns.svc.cluster.local svc.cluster.local cluster.local
options ndots:5
```

`api.github.com` has 2 dots, fewer than 5, so it tries `api.github.com.ns.svc.cluster.local` and so on first.

Fixes: use FQDNs with a trailing dot, set `dnsConfig: options: [{name: ndots, value: "2"}]`, deploy **NodeLocal DNSCache**, scale CoreDNS (and use autoscaling), and set `single-request-reopen` where glibc applies.

> **Follow-up trap:** "Why exactly 5 seconds?" — That's the default resolver timeout. The dropped UDP packet (conntrack insert race) is retried after 5s.

### Q54. How do Kubernetes NetworkPolicies work?
**Level:** Advanced

**They are L3/L4 allow-lists, enforced by the CNI (not by K8s itself). Once any policy selects a pod for ingress or egress, all traffic in that direction not explicitly allowed is denied. Policies are additive (a union), with no deny rules in the core API.**

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny, namespace: app }
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-dns-egress, namespace: app }
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
  - to:
    - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }
      podSelector: { matchLabels: { k8s-app: kube-dns } }
    ports: [{ protocol: UDP, port: 53 }, { protocol: TCP, port: 53 }]
```

> **Follow-up trap:** "You applied default-deny egress and everything broke, even same-namespace calls." — You also blocked DNS. Always allow egress to kube-dns. Also: on a CNI that doesn't enforce policies (e.g. Flannel alone), policies silently do nothing.

### Q55. How does the TLS termination point affect architecture?
**Level:** Advanced

**Options: terminate at the edge LB/CDN (simplest, but traffic is plaintext inside), re-encrypt to the backend (end-to-end TLS), or TLS passthrough (L4, the backend holds the cert, no L7 features at the LB). With a mesh, external TLS terminates at the ingress gateway and mTLS covers east-west.**

> **Follow-up trap:** "Compliance requires encryption in transit everywhere." — Re-encrypt LB → backend (ALB to HTTPS targets, App Gateway end-to-end TLS) and use mesh mTLS inside the cluster.

### Q56. Explain TCP flow control vs congestion control.
**Level:** Advanced

**Flow control protects the **receiver** (the receive window advertised in each ACK). Congestion control protects the **network** (the congestion window, cwnd, grown with slow start and cut on loss). Linux defaults to CUBIC. BBR models bandwidth and RTT instead of reacting to loss.**

Bandwidth-delay product: throughput ≤ window / RTT. A 64KB window at 100ms RTT gives about 5 Mbps, which is why window scaling matters for long-distance transfers.

> **Follow-up trap:** "Cross-region replication is slow even though the bandwidth is high." — The BDP is limited by TCP window and buffer sizes plus RTT. Tune `net.ipv4.tcp_rmem/wmem`, use parallel streams, or enable BBR.

### Q57. What is Nagle's algorithm and delayed ACK?
**Level:** Advanced

**Nagle buffers small writes until the previous segment is ACKed. Delayed ACK waits up to about 40ms before ACKing. Together they can cause 40ms latency spikes in request/response protocols. Fix it with `TCP_NODELAY`.**

> **Follow-up trap:** "Where do you see this?" — Chatty RPC protocols, Redis/DB clients. Most modern clients set `TCP_NODELAY` by default.

### Q58. What is a stateful firewall's connection tracking problem with asymmetric routing?
**Level:** Advanced

**If the forward path goes through firewall A and the return path through firewall B, B sees a SYN-ACK or data without a matching SYN and drops it.**

Cloud: an NVA/Azure Firewall in a hub with UDRs must cover both directions (including the spoke-to-spoke return route). AWS Gateway Load Balancer uses flow stickiness, and appliance mode on the TGW attachment keeps flows symmetric.

> **Follow-up trap:** "Traffic works one way after adding a firewall." — Check the UDR/route table on the **return** subnet.

### Q59. Explain BGP briefly. Why does a DevOps engineer care?
**Level:** Advanced

**BGP is the path-vector routing protocol of the internet and of hybrid cloud. It exchanges prefixes between autonomous systems. You meet it in Direct Connect/ExpressRoute, VPN dynamic routing, Calico (BGP peering pod CIDRs), MetalLB and Azure Route Server.**

> **Follow-up trap:** "Why advertise more specific prefixes?" — Longest prefix match wins. That is used for traffic engineering, and also abused in BGP hijacks.

### Q60. What is longest prefix match?
**Level:** Advanced

**A router chooses the route with the most specific (longest) matching prefix, regardless of the order it was added in. 10.0.1.0/24 beats 10.0.0.0/16, which beats 0.0.0.0/0.**

AWS: `local` VPC routes can't be overridden by less-specific routes. More-specific routes to appliances are allowed for inspection.

> **Follow-up trap:** "You added 0.0.0.0/0 → firewall, but intra-VPC traffic bypasses it." — The `local` route (the VPC CIDR) is more specific. Use more-specific subnet routes or Azure UDRs on each subnet.

### Q61. IPsec: IKE phases, and why do tunnels drop?
**Level:** Advanced

**IKE phase 1 authenticates peers and builds a secure channel (IKE SA). Phase 2 negotiates the IPsec SAs (ESP) for the actual traffic selectors. Tunnels drop due to mismatched proposals (encryption/DH group/lifetime), mismatched traffic selectors with policy-based on-prem devices, DPD timeouts, or idle tunnels with no traffic.**

> **Follow-up trap:** "An AWS VPN tunnel goes down when idle." — AWS expects the customer side to initiate. Configure DPD or send keepalive traffic (an SLA monitor ping), or set the startup action on the AWS side.

### Q62. What is DNSSEC? Does it encrypt DNS?
**Level:** Advanced

**DNSSEC signs DNS records so resolvers can verify authenticity and integrity (a chain of trust via DS/DNSKEY records). It does **not** encrypt. Encryption is DoT (DNS over TLS, port 853) or DoH (DNS over HTTPS).**

> **Follow-up trap:** "What breaks when DNSSEC is misconfigured?" — Validating resolvers return SERVFAIL for the whole zone, typically after an expired signature or a DS mismatch during a key rollover or registrar migration.

### Q63. Explain HTTP keep-alive, connection pooling and why they matter.
**Level:** Advanced

**Keep-alive reuses TCP (and TLS) connections across requests, avoiding handshake RTTs and CPU. Pools cap and reuse connections to dependencies. Without them you get latency, ephemeral port exhaustion and TIME_WAIT buildup.**

> **Follow-up trap:** "After scaling up backends, new pods get no traffic." — Clients hold long-lived pooled connections (gRPC, HTTP/2) to the old pods. Set a max connection age (`MaxConnectionAge` in gRPC), or use L7 balancing.

### Q64. What is HSTS and what are its risks?
**Level:** Advanced

**`Strict-Transport-Security: max-age=31536000; includeSubDomains; preload` tells browsers to use only HTTPS for the domain. It prevents SSL-stripping downgrade attacks.**

> **Follow-up trap:** "Risk?" — With `includeSubDomains`/preload, any HTTP-only subdomain (an internal tool) becomes unreachable in browsers, and preload removal takes months.

### Q65. What is CORS? Is it a security feature for the server?
**Level:** Advanced

**CORS is a browser mechanism that relaxes the same-origin policy. The server declares which origins may read responses (`Access-Control-Allow-Origin`). Non-simple requests trigger an OPTIONS preflight.**

> **Follow-up trap:** "Does CORS protect your API from curl?" — No. It is enforced only by browsers. It protects users' browsers from malicious sites reading responses, and it doesn't replace authentication.

### Q66. How does a WAF differ from a network firewall?
**Level:** Advanced

**A WAF inspects L7 HTTP content (SQLi, XSS, bad bots, rate limits, OWASP rules). Network firewalls filter by L3/L4 IPs, ports and protocols (some NGFWs also do FQDN/IDS). AWS WAF attaches to ALB, CloudFront and API GW. Azure WAF attaches to App Gateway and Front Door.**

> **Follow-up trap:** "The WAF blocks legitimate requests after enabling managed rules." — Run in count/detection mode first, review logs, then add exclusions for specific rules and fields before enforcing.

### Q67. What is egress control, and how do you restrict outbound traffic to specific domains?
**Level:** Advanced

**Restricting by FQDN needs an L7-aware firewall or proxy, because IPs of SaaS endpoints change. Options: AWS Network Firewall (SNI/domain lists), Azure Firewall application rules, a Squid/Envoy egress proxy, Cilium/Calico FQDN policies, Istio egress gateway.**

> **Follow-up trap:** "Why not just resolve the domain and whitelist IPs in a security group?" — CDN/SaaS IPs rotate constantly, so the rules go stale and things break randomly.

### Q68. What is SO_REUSEPORT, and how do NGINX workers share port 80?
**Level:** Advanced

**Traditionally the master binds and workers inherit the socket and compete on accept. With `reuseport`, each worker gets its own socket on the same port and the kernel load-balances new connections across them, reducing lock contention.**

> **Follow-up trap:** "Can two unrelated processes bind the same port?" — Only if both set SO_REUSEPORT and share the same effective UID. Otherwise you get `EADDRINUSE`.

### Q69. Explain how a Kubernetes Service of type LoadBalancer preserves (or loses) the client IP.
**Level:** Advanced

**With `externalTrafficPolicy: Cluster` (default), traffic can hop to a pod on another node via SNAT, so the pod sees the node IP. `Local` keeps the client IP and avoids the extra hop, but only nodes with local pods pass health checks, which can unbalance load.**

AWS LB Controller in IP target mode sends directly to pod IPs. Use proxy protocol or XFF (ALB) for client IPs at L7.

> **Follow-up trap:** "`Local` policy and uneven traffic?" — The LB balances per node, not per pod. A node with 1 pod gets as much traffic as a node with 5. Use topology spread or IP-target mode.

### Q70. What is Gateway API, and how does it compare to Ingress?
**Level:** Advanced

**Gateway API is the successor to Ingress. It is role-oriented (GatewayClass → infra provider, Gateway → platform/ops, HTTPRoute/GRPCRoute/TLSRoute → app teams) and supports header matching, traffic splitting and cross-namespace routing natively without annotation sprawl.**

> **Follow-up trap:** "Why move off Ingress?" — Ingress features are vendor-specific annotations and not portable, and ingress-nginx has been retired by the K8s project (maintenance ended March 2026). Gateway API is the standard and is supported by Istio, Envoy Gateway, Cilium, NGINX Gateway Fabric, and the AWS/Azure controllers.

### Q71. What causes intermittent "connection reset by peer" behind an LB or NAT?
**Level:** Advanced

**Idle timeouts. NAT gateways and LBs drop idle flows (AWS NAT GW: 350s, NLB: 350s TCP, ALB: 60s default, Azure LB/NAT: 4 min by default). The next packet on the "open" pooled connection gets a RST.**

Fixes: TCP keepalives shorter than the idle timeout (`net.ipv4.tcp_keepalive_time`), pool idle eviction, and app-level keepalive/heartbeats.

> **Follow-up trap:** "Only long-running DB connections from Lambda/containers through NAT reset." — Classic NAT idle timeout. Enable keepalive in the DB driver.

### Q72. How would you design network security for a 3-tier app in the cloud?
**Level:** Advanced

**Public subnets hold only LBs, NAT and the WAF. The app tier sits in private subnets and accepts only traffic from the LB security group. The data tier sits in isolated subnets and accepts only traffic from the app SG on the DB port. Add private endpoints for PaaS, no public IPs on compute, egress through a firewall or NAT, flow logs on, and SSM/Bastion for access.**

Defence in depth: WAF → LB (TLS) → SG/NSG (stateful, SG-to-SG referencing / ASGs) → NACL (coarse subnet guardrails) → NetworkPolicy/mesh mTLS in K8s → app auth.

> **Follow-up trap:** "How do you verify it?" — VPC Flow Logs / NSG flow logs (VNet flow logs on Azure), AWS Reachability Analyzer / Azure Network Watcher IP flow verify, and periodic external scans.

### Q73. VPC Flow Logs show "REJECT" for traffic — which control rejected it?
**Level:** Advanced

**Flow logs don't say whether it was a security group or a NACL. Reason it out: if the inbound record shows ACCEPT and the response shows REJECT, it's a stateless **NACL** blocking return ports (SGs are stateful, so the response would be allowed). If the inbound is REJECTed, it could be either. Check both, or use Reachability Analyzer.**

> **Follow-up trap:** "Do flow logs capture everything?" — No. Traffic to the Amazon DNS resolver, the instance metadata service (169.254.169.254), DHCP and Windows license activation isn't logged. Flow logs also record metadata only, never payloads (use Traffic Mirroring for that).
