{ pkgs, lib, module }:

let
	evaluated = lib.nixosSystem {
		system = pkgs.stdenv.hostPlatform.system;
		modules = [
			module
			{
				boot.isContainer = true;
				system.stateVersion = "26.05";
				users.users.operator = {
					isNormalUser = true;
					uid = 1000;
					group = "users";
					home = "/home/operator";
				};
				services.unix-mail-redux = {
					enable = true;
					owner = "operator";
					humanLocalPart = "peter";
					domain = "agents.home.arpa";
					tailscaleDomain = "mail.example.ts.net";
					trustUnsignedHumanMail = true;
						mailboxRoutes = { einstein = "/home/operator"; };
					wakeProjects = [ "*" ];
					terminalWakeProjects = [ "validate" ];
					herdrWakeCommand = "/opt/test/guarded-wake";
					hcCommand = "/opt/test/hc";
				};
			}
		];
	};
	cfg = evaluated.config;
	options = evaluated.options;
	mail = cfg.services.unix-mail-redux;
in
assert cfg.services.postfix.enable;
assert !cfg.services.postfix.enableSmtp;
assert cfg.services.postfix.enableSubmissions;
assert cfg.services.postfix.virtualMapType == "regexp";
assert cfg.services.postfix.settings.main.default_transport ==
	"error:Internet delivery disabled by UNIX MAIL REDUX";
assert cfg.services.postfix.settings.main.mailbox_transport ==
	"lmtp:unix:private/dovecot-lmtp";
assert cfg.services.dovecot2.enable;
assert lib.versionAtLeast cfg.services.dovecot2.package.version "2.4";
assert cfg.services.dovecot2.settings.mail_driver == "maildir";
assert cfg.services.dovecot2.settings.mail_path == mail.mailDirectory;
assert cfg.services.dovecot2.settings.auth_username_format == "%{user | username}";
assert cfg.services.dovecot2.settings.auth_allow_cleartext;
assert cfg.services.dovecot2.settings.service != [ ];
assert (builtins.elemAt cfg.services.dovecot2.settings.service 0)."inet_listener imap".port == 143;
assert cfg.services.dovecot2.settings.lmtp_save_to_detail_mailbox;
assert cfg.services.dovecot2.settings.recipient_delimiter == "+";
assert cfg.services.dovecot2.settings."namespace inbox".inbox;
assert cfg.services.dovecot2.settings."namespace inbox".separator == ".";
assert builtins.any (pkg: pkg.pname or null == "dovecot-pigeonhole") cfg.environment.systemPackages;
assert cfg.services.dovecot2.settings."protocol lmtp".mail_plugins.sieve;
assert cfg.services.dovecot2.settings."sieve_script agent_lowercase".type == "before";
assert cfg.services.dovecot2.settings."sieve_script agent_lowercase".driver == "file";
assert cfg.services.dovecot2.settings.sieve_script_bin_path != null;
assert cfg.networking.firewall.interfaces.tailscale0.allowedTCPPorts == [ 143 465 993 ];
assert cfg.systemd.services ? unix-mail-redux-credentials;
assert cfg.systemd.services ? unix-mail-redux-tls;
# The provisioner is ordered before the mail services, so waiting for their
# reload jobs here deadlocks systemd. Queue them without waiting instead.
assert lib.hasInfix "--no-block try-reload-or-restart dovecot.service postfix.service"
	cfg.systemd.services.unix-mail-redux-tls.script;
assert cfg.systemd.services ? unix-mail-redux-watch;
assert cfg.systemd.services.unix-mail-redux-watch.serviceConfig.User == "operator";
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_HERDR == "/home/operator/.nix-profile/bin/herdr";
assert cfg.systemd.services.unix-mail-redux-watch.environment.HERDR_SOCKET_PATH == "/home/operator/.config/herdr/herdr.sock";
assert builtins.fromJSON cfg.systemd.services.unix-mail-redux-watch.environment.POST_MAILBOX_ROUTES == { einstein = "/home/operator"; };
assert !(cfg.systemd.services.unix-mail-redux-watch.environment ? POST_TMUX);
assert !(cfg.systemd.services.unix-mail-redux-watch.environment ? HERDR_ENV);
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_WAKE_PROJECTS == "*";
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_TERMINAL_WAKE_PROJECTS == "validate";
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_HERDR_WAKE == "/opt/test/guarded-wake";
# The watcher reaches herdr-core only through the operator-named hc.
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_HC == "/opt/test/hc";
assert cfg.systemd.services.unix-mail-redux-watch.environment.LLMSEND_HERDR == mail.herdrCommand;
assert options.services.unix-mail-redux.terminalWakeProjects.default == [];
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_HUMAN_ADDRESS ==
	"peter@agents.home.arpa";
assert cfg.systemd.services.unix-mail-redux-watch.environment.POST_TRUST_UNSIGNED_HUMAN_MAIL ==
	"true";
assert options.services.unix-mail-redux.allowDetachedCodexWake.default == false;
assert cfg.systemd.timers ? unix-mail-redux-tls;
assert lib.hasInfix "peter@agents\\.home\\.arpa" cfg.services.postfix.virtual;
assert lib.hasInfix "Agents.$1" cfg.services.postfix.virtual;
pkgs.runCommand "unix-mail-redux-module-eval" { } ''
	${pkgs.gnugrep}/bin/grep -Fq 'set :lower "agent" "''${1}";' ${cfg.services.dovecot2.settings."sieve_script agent_lowercase".path}
	${pkgs.gnugrep}/bin/grep -Fq 'fileinto :create "Agents.''${agent}";' ${cfg.services.dovecot2.settings."sieve_script agent_lowercase".path}
	touch "$out"
''
