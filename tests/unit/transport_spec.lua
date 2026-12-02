local transport = require("transport")

describe("Himalaya command construction", function()
	it("passes attachments as separate literal arguments for compose and reply", function()
		local files = {"/tmp/a b.md", "/tmp/$(touch nope).bin"}
		for _, argv in ipairs({
			transport.compose({executable="himalaya"}, "a", "b", "s", nil, files),
			transport.reply_candidate({executable="himalaya"}, "box", "1", "a", nil, files),
		}) do
			assert.same({"--attach", files[1], "--attach", files[2]},
				{unpack(argv, #argv-3)})
		end
	end)
	local config = {
		executable = "/run/current-system/sw/bin/himalaya",
		config = "/home/test/.config/post/himalaya.toml",
		account = "unix_mail_redux",
	}

	it("builds argv without shell interpolation", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"--json",
			"envelope", "list",
			"--mailbox", "Agents.odd;touch nope",
		}, transport.list(config, "Agents.odd;touch nope", "json"))
	end)

	it("builds read argv with an explicit mailbox", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"message", "read", "42",
			"--mailbox", "Agents.validate",
		}, transport.read(config, "Agents.validate", "42", "human"))
	end)

	it("builds mailbox creation and subscription argv and classifies only missing mailboxes", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"imap", "create", "Agents.hulk",
		}, transport.create_mailbox(config, "Agents.hulk"))
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"imap", "subscribe", "Agents.hulk",
		}, transport.subscribe_mailbox(config, "Agents.hulk"))
		assert.is_true(transport.mailbox_missing({
			rc = 1,
			stderr = "IMAP SELECT failed: NO Mailbox doesn't exist: Agents.hulk\n",
		}))
		assert.is_false(transport.mailbox_missing({
			rc = 1,
			stderr = "IMAP authentication failed\n",
		}))
	end)

	it("builds an explicit Seen flag update", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"flag", "add", "--flag", "seen", "42",
			"--mailbox", "Agents.validate",
		}, transport.mark_seen(config, "Agents.validate", "42"))
	end)

	it("builds fleet status argv", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"--json",
			"mailbox", "list",
		}, transport.status(config, "json"))
	end)

	it("builds a send command without exposing the body in argv", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"message", "compose",
			"--from", "einstein@agents.home.arpa",
			"--to", "validate@agents.home.arpa",
			"--subject", "Bound the scanner",
			"--save", "Sent",
			"--send",
		}, transport.compose(
			config,
			"einstein@agents.home.arpa",
			"validate@agents.home.arpa",
			"Bound the scanner"
		))
	end)

	it("builds separate reply preparation and candidate-send commands", function()
		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"message", "reply", "42",
			"--mailbox", "Agents.validate",
			"--from", "validate@agents.home.arpa",
		}, transport.reply_candidate(
			config,
			"Agents.validate",
			"42",
			"validate@agents.home.arpa"
		))

		assert.same({
			"/run/current-system/sw/bin/himalaya",
			"--config", "/home/test/.config/post/himalaya.toml",
			"--account", "unix_mail_redux",
			"message", "send", "--save", "Sent",
		}, transport.send_candidate(config))
	end)
end)
