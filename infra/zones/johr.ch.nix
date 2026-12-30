# johr.ch: mail at Purelymail. Built at Infomaniak ahead of the move; the
# registrar still delegates to GoDaddy (ns77/ns78.domaincontrol.com) until the
# nameservers are switched to ns11/ns12.infomaniak.ch.
#
# `data` is the record's value in parts, the shape the provider reads back:
# ip (A, AAAA), target (CNAME, NS, MX), priority (MX), value (TXT, unquoted).
# "." is the zone apex.
{
  ns1 = {
    source = ".";
    type = "NS";
    data.target = "ns11.infomaniak.ch";
    importId = 41110199;
  };
  ns2 = {
    source = ".";
    type = "NS";
    data.target = "ns12.infomaniak.ch";
    importId = 41110200;
  };

  # Purelymail: the records its DNS page lists for the domain.
  mx = {
    source = ".";
    type = "MX";
    data = {
      priority = 10;
      target = "mailserver.purelymail.com";
    };
    importId = 41110213;
  };
  spf = {
    source = ".";
    type = "TXT";
    data.value = "v=spf1 include:_spf.purelymail.com ~all";
    importId = 41110214;
  };
  purelymail_ownership = {
    source = ".";
    type = "TXT";
    data.value = "purelymail_ownership_proof=cb82356a3b877b2528a8bab10f20fd5b2c419343f965481fceb648f1c6399ff33854ec6a50f7a3a90b14ea9001341ee067f04f7851c60f32395f4cb3810b2aca";
    importId = 41110215;
  };
  dmarc = {
    source = "_dmarc";
    type = "CNAME";
    data.target = "dmarcroot.purelymail.com";
    importId = 41110218;
  };
  autoconfig = {
    source = "autoconfig";
    type = "CNAME";
    data.target = "autoconfig.purelymail.com";
    importId = 41110219;
  };
  dkim1 = {
    source = "purelymail1._domainkey";
    type = "CNAME";
    data.target = "key1.dkimroot.purelymail.com";
    importId = 41110220;
  };
  dkim2 = {
    source = "purelymail2._domainkey";
    type = "CNAME";
    data.target = "key2.dkimroot.purelymail.com";
    importId = 41110221;
  };
  dkim3 = {
    source = "purelymail3._domainkey";
    type = "CNAME";
    data.target = "key3.dkimroot.purelymail.com";
    importId = 41110222;
  };

  # Google Search Console.
  google_verify = {
    source = ".";
    type = "TXT";
    data.value = "google-site-verification=41zPIRyLf7pnibjzp97OTUY4qg3_6ladl1jiaomM8d4";
    importId = 41110216;
  };
  google_verify_sub = {
    source = "google";
    type = "TXT";
    data.value = "google-site-verification=41zPIRyLf7pnibjzp97OTUY4qg3_6ladl1jiaomM8d4";
    importId = 41110217;
  };

  # GitHub Pages.
  apps = {
    source = "apps";
    type = "CNAME";
    data.target = "oel2002.github.io";
    importId = 41110223;
  };

  # linkedin.johr.ch: a web redirect to the LinkedIn profile. The A/AAAA point
  # at Infomaniak's redirect servers; the TXT records carry the target and the
  # scheme.
  linkedin_a = {
    source = "linkedin";
    type = "A";
    data.ip = "84.16.66.164";
    importId = 41110293;
  };
  linkedin_aaaa = {
    source = "linkedin";
    type = "AAAA";
    data.ip = "2001:1600:0:aaaa::2:14";
    importId = 41110294;
  };
  linkedin_target = {
    source = "linkedin";
    type = "TXT";
    data.value = "1|www.linkedin.com/in/leo-johr";
    importId = 41110295;
  };
  linkedin_scheme = {
    source = "linkedin";
    type = "TXT";
    data.value = "p|https";
    importId = 41110296;
  };
}
