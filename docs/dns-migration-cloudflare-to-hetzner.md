# Moving a domain from Cloudflare DNS to Hetzner DNS

Checklist for moving a zone (for example releaseloom) from Cloudflare to Hetzner Cloud DNS.
Replace `example.com` below with your domain. Plan for 2–3 days end to end: most of it is
waiting for DNS caches, and the only risky step is DNSSEC (step 2).

Hetzner nameservers (confirm them on the zone page in the Hetzner Console after step 4):

```
hydrogen.ns.hetzner.com
oxygen.ns.hetzner.com
helium.ns.hetzner.de
```

## 0. Check before you start

1. **Where is the domain registered?** Cloudflare dashboard → *Domain Registration → Manage Domains*.
   - **Registered at Cloudflare Registrar:** Cloudflare Registrar only works with Cloudflare DNS, so
     you cannot point it at Hetzner. Transfer the domain to another registrar first (keep
     Cloudflare DNS during the transfer). Unlock it and get the auth code in Cloudflare; a domain
     can't be transferred within 60 days of registration or a previous transfer.
   - **Registered elsewhere:** note the registrar; you change the nameservers there in step 5.
2. **Which Cloudflare features depend on Cloudflare hosting the DNS?** These stop working after
   the move, so replace them first:
   - Proxied (orange-cloud) records: traffic will go straight to your origin, without Cloudflare's
     CDN, WAF or edge TLS. The origin must serve its own valid certificate (cert-manager in this
     cluster does that).
   - Email Routing (MX records pointing at `*.mx.cloudflare.net`): set up another mail provider or
     forwarder first.
   - Cloudflare Tunnels, Page/Redirect Rules, Workers routes, Pages or R2 custom domains on this
     zone.
   - A CNAME at the zone apex (`example.com`). Cloudflare flattens it; standard DNS (Hetzner)
     doesn't allow it. Replace it with A/AAAA records.
3. **Is DNSSEC on?** Cloudflare → *DNS → Settings → DNSSEC*. Hetzner's Cloud DNS API has no DNSSEC
   options, so plan to run the zone without DNSSEC.

## 1. Lower the TTLs (one day ahead)

Cloudflare → *DNS → Records*: set the TTL of every DNS-only (grey-cloud) record to 5 minutes.
Proxied records already use *Auto* (5 minutes). Changes then propagate quickly during the move.

## 2. Turn off DNSSEC (one to two days ahead) — don't skip

1. Cloudflare → *DNS → Settings → DNSSEC* → **Disable**.
2. If the registrar is not Cloudflare, delete the **DS record** at the registrar as well.
3. Wait until the DS record is gone from the parent zone; this can take a day or more:

   ```bash
   dig DS example.com +short
   ```

   It must print nothing before you continue. If you switch nameservers while a DS record still
   points at Cloudflare's keys, validating resolvers (Google, 1.1.1.1, Quad9, most ISPs) answer
   SERVFAIL and the domain goes offline.

## 3. Export and prepare the zone file

1. Cloudflare → *DNS → Records → Import and Export* → **Export** (BIND file). Proxied records are
   exported with their real origin values.
2. Edit the file:
   - Replace the `SOA` record with Hetzner's:
     ```
     @ IN SOA hydrogen.ns.hetzner.com. dns.hetzner.com. 2026112801 86400 10800 3600000 3600
     ```
   - Replace the Cloudflare `NS` records at `@` with Hetzner's:
     ```
     @ IN NS hydrogen.ns.hetzner.com.
     @ IN NS oxygen.ns.hetzner.com.
     @ IN NS helium.ns.hetzner.de.
     ```
     Hetzner's import rejects a file without its own SOA and NS records.
   - Remove records you are replacing (Email Routing MX/TXT, an apex CNAME, records only Cloudflare
     services use).
   - Optional: leave out the records that external-dns in this cluster will manage later.
3. Keep the file. From now on, **don't edit records in Cloudflare**, or make every change in both
   places until the move is finished.

## 4. Create the zone at Hetzner

1. Hetzner Console → the **same project as the cluster** (its API token is what external-dns and
   cert-manager will use) → *DNS* → **Create zone** → `example.com`, **primary** mode → import the
   zone file.
2. Check that Hetzner answers correctly *before* you switch, and compare with Cloudflare:

   ```bash
   dig @hydrogen.ns.hetzner.com example.com A +short
   ```
   ```bash
   dig @hydrogen.ns.hetzner.com example.com MX +short
   ```
   ```bash
   dig @hydrogen.ns.hetzner.com www.example.com +short
   ```

## 5. Switch the nameservers at the registrar

At the registrar, replace the two Cloudflare nameservers (`*.ns.cloudflare.com`) with the three
Hetzner nameservers listed at the top. **Don't delete the zone in Cloudflare yet**: resolvers that
cached the old NS records keep asking Cloudflare for up to two days.

## 6. Verify

```bash
dig NS example.com +short
```
```bash
dig example.com A +trace
```

The zone page in the Hetzner Console shows when the delegation points at Hetzner. Give it 24–48
hours before the cleanup.

## 7. Clean up Cloudflare

1. After 48 hours, remove the site: Cloudflare → domain → *Overview → Advanced Actions → Remove site
   from Cloudflare*. (Cloudflare also marks a zone *Moved* once it is no longer delegated and
   deletes it after a few days.)
2. Revoke the Cloudflare API token, and roll the Global API Key if this repo's
   `cloud_flare_api_key` used it. They are no longer needed once external-dns and cert-manager use
   Hetzner DNS.

## 8. In this repo

The apps migration (external-dns and cert-manager with the official Hetzner webhooks) uses a
Hetzner Cloud API token from the same project as the zone. The old `hcloud_dns_api_token` from
dns.hetzner.com no longer works: that API was shut down in May 2026.
