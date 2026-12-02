{ pkgs, module, package }:

let
	testCertificateDays = 36500;
	testCertificateMinimumRemainingSeconds = 50 * 365 * 24 * 60 * 60;
	testTls = pkgs.runCommand "unix-mail-redux-test-tls" {
		nativeBuildInputs = [ pkgs.openssl ];
	} ''
		mkdir -p "$out"
		openssl req -x509 -newkey rsa:2048 -nodes -days ${toString (testCertificateDays + 1)} \
			-subj /CN=UNIX-MAIL-REDUX-Test-CA \
			-addext basicConstraints=critical,CA:TRUE \
			-addext keyUsage=critical,keyCertSign,cRLSign \
			-keyout "$out/ca.key" -out "$out/ca.crt"
		openssl req -new -newkey rsa:2048 -nodes \
			-subj /CN=mail.example.ts.net \
			-addext subjectAltName=DNS:mail.example.ts.net,IP:127.0.0.1 \
			-keyout "$out/server.key" -out "$out/server.csr"
		openssl x509 -req -days ${toString testCertificateDays} \
			-in "$out/server.csr" \
			-CA "$out/ca.crt" -CAkey "$out/ca.key" -CAcreateserial \
			-copy_extensions copy -out "$out/server.crt"
	'';
in
pkgs.testers.runNixOSTest {
	name = "unix-mail-redux-server";

	nodes.machine = { config, lib, pkgs, ... }:
	let
		fakeTailscale = pkgs.writeShellScriptBin "tailscale" ''
			cert_file=
			key_file=
			while [ "$#" -gt 0 ]; do
				case "$1" in
					--cert-file) cert_file="$2"; shift 2 ;;
					--key-file) key_file="$2"; shift 2 ;;
					*) shift ;;
				esac
			done
			test -n "$cert_file" && test -n "$key_file" || exit 1
			${pkgs.coreutils}/bin/cp ${testTls}/server.crt "$cert_file"
			${pkgs.coreutils}/bin/cp ${testTls}/server.key "$key_file"
		'';
		actualModule = import ../../nix/module.nix { inherit config lib pkgs; };
		actualTlsScript = actualModule.config.content.systemd.services.unix-mail-redux-tls.script;
	in {
		imports = [ module ];
		system.stateVersion = "26.05";

		users.users.operator = {
			isNormalUser = true;
			uid = 1000;
			group = "users";
			home = "/home/operator";
		};

		networking.extraHosts = ''
			127.0.0.1 mail.example.ts.net
		'';
		security.pki.certificateFiles = [ "${testTls}/ca.crt" ];

		environment.systemPackages = with pkgs; [
			curl
			openssl
			package
			swaks
		];

		services.unix-mail-redux = {
			enable = true;
			owner = "operator";
			humanLocalPart = "peter";
			domain = "agents.home.arpa";
			tailscaleDomain = "mail.example.ts.net";
			tailscaleInterface = "lo";
		};

		# The certificate provider is fake, but keep the actual provisioner and
		# its ordering against the real mail services. No host services are used.
		systemd.services.unix-mail-redux-tls = {
			requires = lib.mkForce [ ];
			after = lib.mkForce [ ];
			wants = lib.mkForce [ ];
			script = assert lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.tailscale}/bin/tailscale") actualTlsScript;
				lib.mkForce (lib.replaceStrings
				[ "${pkgs.tailscale}/bin/tailscale" ]
				[ "${fakeTailscale}/bin/tailscale" ] actualTlsScript);
		};
	};

	testScript = ''
from datetime import timedelta
import json

start_all()
machine.wait_for_unit("postfix.service")
machine.wait_for_unit("dovecot.service")
machine.wait_for_open_port(143)
machine.wait_for_open_port(465)
machine.wait_for_open_port(993)
# Force an actual certificate change while both mail daemons are running. The
# old synchronous reload blocks forever because the reload jobs are ordered
# after this still-active provisioner; this bounded call must complete.
machine.succeed("printf stale > /var/lib/unix-mail-redux/tls/mail.example.ts.net.crt")
machine.succeed("timeout 30 systemctl start unix-mail-redux-tls.service")
machine.wait_until_succeeds(
	'test -z "$(systemctl show -p Job --value dovecot.service)" '
	'&& test -z "$(systemctl show -p Job --value postfix.service)"',
	timeout=timedelta(seconds=60),
)
machine.wait_until_succeeds("systemctl is-active --quiet dovecot.service && systemctl is-active --quiet postfix.service")
machine.succeed("cmp ${testTls}/server.crt /var/lib/unix-mail-redux/tls/mail.example.ts.net.crt")
# Cached Nix derivations must not become invalid merely because the binary
# cache retained this test fixture. Preserve at least 50 years of headroom.
machine.succeed(
	"openssl x509 -checkend ${toString testCertificateMinimumRemainingSeconds} -noout "
	"-in /var/lib/unix-mail-redux/tls/mail.example.ts.net.crt"
)

password = machine.succeed("cat /home/operator/.config/post/password").strip()
# Swaks reparses a leading '+' password as an option, even with --password=.
# Its documented netrc path avoids that parser; this is private VM test data.
machine.succeed(
    "umask 077; printf '%s\\n' 'machine 127.0.0.1 login operator password "
    + password + "' > /root/.netrc"
)
plain_imap = machine.succeed(
    "curl --silent --show-error "
    "--user operator:'" + password + "' "
    "imap://127.0.0.1:143/ -X 'LIST \"\" \"*\"'"
)
assert "INBOX" in plain_imap

# A project with no prior delivery still has a usable empty inbox. post creates
# and subscribes the canonical mailbox through IMAP, then retries the list.
empty_hulk = machine.succeed("post list --as hulk --json")
assert json.loads(empty_hulk) == {"envelopes": []}
empty_mailboxes = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/ -X 'LIST \"\" \"Agents.hulk\"'"
)
assert "Agents.hulk" in empty_mailboxes
empty_subscriptions = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/ -X 'LSUB \"\" \"Agents.hulk\"'"
)
assert "Agents.hulk" in empty_subscriptions

send = (
    "swaks --server 127.0.0.1:465 --tls-on-connect "
    "--auth LOGIN --auth-user operator --auth-password "
    "--from validate@agents.home.arpa "
    "--to sctui_rust@agents.home.arpa "
    "--header 'Subject: Integration delivery' "
	"--header 'Message-ID: <integration-root@agents.home.arpa>' "
    "--body 'mail crossed SMTP, LMTP, Maildir, and IMAP'"
)
machine.succeed(send)

search_command = (
    "curl --insecure --silent --show-error "
    "--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.sctui_rust -X 'SEARCH ALL'"
)
machine.wait_until_succeeds(
	search_command + " | grep -qF 'SEARCH 1'",
	timeout=timedelta(seconds=20),
)
search = machine.succeed(search_command)
assert "SEARCH 1" in search

message = machine.succeed(
    "curl --insecure --silent --show-error "
    "--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.sctui_rust -X 'FETCH 1 BODY.PEEK[]'"
)
assert "Subject: Integration delivery" in message
assert "Message-ID: <integration-root@agents.home.arpa>" in message
assert "mail crossed SMTP, LMTP, Maildir, and IMAP" in message
machine.succeed(
    "! journalctl -u postfix.service --no-pager "
    "| grep -Fq 'address with illegal extension'"
)

seen_before = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.sctui_rust -X 'SEARCH SEEN'"
)
assert "SEARCH 1" not in seen_before
machine.succeed("post read 1 --as sctui_rust >/dev/null")
machine.wait_until_succeeds(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.sctui_rust -X 'SEARCH SEEN' "
	"| grep -qF 'SEARCH 1'",
	timeout=timedelta(seconds=20),
)

machine.succeed(
	"post reply 1 --as sctui_rust --yes "
	"--body 'The threaded reply crossed the same account.'"
)
reply_search_command = (
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.validate -X 'SEARCH ALL'"
)
machine.wait_until_succeeds(
	reply_search_command + " | grep -qF 'SEARCH 1'",
	timeout=timedelta(seconds=20),
)
reply_message = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.validate -X 'FETCH 1 BODY.PEEK[]'"
)
assert "Subject: Re: Integration delivery" in reply_message
assert "In-Reply-To: <integration-root@agents.home.arpa>" in reply_message
assert "References: <integration-root@agents.home.arpa>" in reply_message
assert "The threaded reply crossed the same account." in reply_message

# Mixed-case and uppercase agent addresses must normalize to the same lowercase
# Agents.<name> mailbox so post and the watcher see them without autocreating
# case-split folders.
mixed_case_send = (
	"swaks --server 127.0.0.1:465 --tls-on-connect "
	"--auth LOGIN --auth-user operator --auth-password "
	"--from peter@agents.home.arpa "
	"--to Turing@agents.home.arpa "
	"--header 'Subject: Capitalized agent delivery' "
	"--header 'Message-ID: <capitalized-turing@agents.home.arpa>' "
	"--body 'first message to capitalized address'"
)
machine.succeed(mixed_case_send)
upper_case_send = (
	"swaks --server 127.0.0.1:465 --tls-on-connect "
	"--auth LOGIN --auth-user operator --auth-password "
	"--from peter@agents.home.arpa "
	"--to TURING@AGENTS.HOME.ARPA "
	"--header 'Subject: Uppercase agent delivery' "
	"--header 'Message-ID: <uppercase-turing@agents.home.arpa>' "
	"--body 'second message to uppercase address'"
)
machine.succeed(upper_case_send)

turing_search_command = (
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/Agents.turing -X 'SEARCH ALL'"
)
machine.wait_until_succeeds(
	turing_search_command + " | grep -qF 'SEARCH 1 2'",
	timeout=timedelta(seconds=20),
)
agent_mailboxes = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/ -X 'LIST \"\" \"Agents.*\"'"
)
assert "Agents.turing" in agent_mailboxes
assert "Agents.Turing" not in agent_mailboxes
assert "Agents.TURING" not in agent_mailboxes

subscribed_mailboxes = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/ -X 'LSUB \"\" \"Agents.*\"'"
)
assert "Agents.turing" in subscribed_mailboxes

turing_list = machine.succeed("post list --as Turing --json")
assert "Capitalized agent delivery" in turing_list
assert "Uppercase agent delivery" in turing_list
turing_read = machine.succeed("post read 1 --as Turing")
assert "first message to capitalized address" in turing_read
machine.succeed(
	"post reply 1 --as Turing --yes "
	"--body 'Reply from lowercase canonical mailbox.'"
)

# Capitalized human address still routes to INBOX, never Agents.peter.
human_case_send = (
	"swaks --server 127.0.0.1:465 --tls-on-connect "
	"--auth LOGIN --auth-user operator --auth-password "
	"--from turing@agents.home.arpa "
	"--to Peter@agents.home.arpa "
	"--header 'Subject: Capitalized human delivery' "
	"--body 'human inbox check'"
)
machine.succeed(human_case_send)
inbox_search = (
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/INBOX -X 'SEARCH SUBJECT \"Capitalized human delivery\"'"
)
machine.wait_until_succeeds(
	inbox_search + " | grep -Eq 'SEARCH [0-9]+'",
	timeout=timedelta(seconds=20),
)
agent_mailboxes_after_human = machine.succeed(
	"curl --insecure --silent --show-error "
	"--user operator:'" + password + "' "
	"imaps://127.0.0.1:993/ -X 'LIST \"\" \"Agents.*\"'"
)
assert "Agents.peter" not in agent_mailboxes_after_human
assert "Agents.Peter" not in agent_mailboxes_after_human

relay = send.replace(
    "--to sctui_rust@agents.home.arpa",
    "--to outside@example.com --quit-after RCPT",
)
machine.fail(relay)
'';
}
