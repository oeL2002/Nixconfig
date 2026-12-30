_: {
  mailserver = {
    enable = true;

    # -------------------------------------------------------
    # Domain & Hostname
    # -------------------------------------------------------
    fqdn = "mail.example.com"; # FILL IN: the hostname of this mail server
    domains = ["example.com"]; # FILL IN: the domain(s) you want to handle mail for

    # -------------------------------------------------------
    # TLS — Let's Encrypt is the easiest option
    # -------------------------------------------------------
    certificateScheme = "acme-nginx"; # automatically obtains & renews certs via ACME

    # -------------------------------------------------------
    # Mail Accounts
    # -------------------------------------------------------
    # Each key is a full email address.
    # Generate a hashed password with:  mkpasswd -m bcrypt
    loginAccounts = {
      "user@example.com" = {
        # FILL IN: replace with a real address
        hashedPasswordFile = "/run/secrets/mail_user_password"; # FILL IN: path to a file containing the bcrypt hash
        aliases = ["postmaster@example.com"];
      };
    };

    # -------------------------------------------------------
    # Storage
    # -------------------------------------------------------
    mailDirectory = "/var/vmail"; # where mail is stored on disk

    # -------------------------------------------------------
    # Ports (defaults shown — change only if needed)
    # -------------------------------------------------------
    # SMTP submission  : 587 (STARTTLS)
    # SMTPS            : 465 (implicit TLS)
    # IMAP             : 143 (STARTTLS)
    # IMAPS            : 993 (implicit TLS)

    # -------------------------------------------------------
    # Optional extras
    # -------------------------------------------------------
    # Spam filtering via rspamd (enabled by default in nixos-mailserver)
    # Virus scanning via ClamAV — enable if you want it:
    # virusScanning = true;

    # DKIM signing is enabled automatically.
    # After deploying, add the DNS TXT record printed by:
    #   cat /var/dkim/<domain>.mail.txt
  };

  # Open the required firewall ports
  networking.firewall.allowedTCPPorts = [25 465 587 143 993];
}
