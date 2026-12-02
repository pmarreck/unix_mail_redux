local M = {}

local function base(config, format)
	local argv = { config.executable }
	if config.config then
		table.insert(argv, "--config")
		table.insert(argv, config.config)
	end
	if config.account then
		table.insert(argv, "--account")
		table.insert(argv, config.account)
	end
	if format == "json" then
		table.insert(argv, "--json")
	end
	return argv
end

local function append(argv, values)
	for _, value in ipairs(values) do
		table.insert(argv, value)
	end
	return argv
end

function M.list(config, mailbox, format)
	return append(base(config, format), {
		"envelope", "list", "--mailbox", mailbox,
	})
end

function M.create_mailbox(config, mailbox)
	return append(base(config), { "imap", "create", mailbox })
end

function M.subscribe_mailbox(config, mailbox)
	return append(base(config), { "imap", "subscribe", mailbox })
end

function M.mailbox_missing(result)
	local diagnostic = (result.stderr or "") .. (result.stdout or "")
	return diagnostic:find("Mailbox doesn't exist:", 1, true) ~= nil
end

function M.read(config, mailbox, id, format)
	return append(base(config, format), {
		"message", "read", id, "--mailbox", mailbox,
	})
end

function M.mark_seen(config, mailbox, id)
	return append(base(config), {
		"flag", "add", "--flag", "seen", id, "--mailbox", mailbox,
	})
end

function M.status(config, format)
	return append(base(config, format), { "mailbox", "list" })
end

local function attach(argv, attachments)
	for _, path in ipairs(attachments or {}) do
		append(argv, {"--attach", path})
	end
	return argv
end

function M.compose(config, from, to, subject, format, attachments)
	return attach(append(base(config, format), {
		"message", "compose",
		"--from", from,
		"--to", to,
		"--subject", subject,
		"--save", "Sent",
		"--send",
	}), attachments)
end

function M.reply_candidate(config, mailbox, id, from, format, attachments)
	return attach(append(base(config, format), {
		"message", "reply", id,
		"--mailbox", mailbox,
		"--from", from,
	}), attachments)
end

function M.send_candidate(config, format)
	return append(base(config, format), {
		"message", "send", "--save", "Sent",
	})
end

return M
