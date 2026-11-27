local uv = require("luv")
local process = require("process")

describe("real Himalaya MIME attachments (offline)", function()
	it("preserves image metadata, filenames, and binary bytes without an SMTP connection", function()
		local root = assert(uv.fs_mkdtemp((os.getenv("TMPDIR") or "/tmp") .. "/mime-attachments-XXXXXX"))
		local function write(name, body)
			local path = root .. "/" .. name
			local f = assert(io.open(path, "wb")); assert(f:write(body)); assert(f:close())
			return path
		end
		local mailbox = root .. "/mail"
		assert(uv.fs_mkdir(mailbox, 448))
		-- Himalaya 3 removed m2dir; maildir is the supported local backend.
		-- Compose needs a sender backend configured, but must not contact it.
		local config = write("himalaya.toml", '[accounts.test]\ndefault = true\nmaildir.root = '
			.. require("cjson").encode(mailbox):gsub("\\/", "/")
			.. '\nsmtp.server = "smtp://127.0.0.1:1"\n')
		local a = write("a b.md", "# Read me\n")
		local bytes = {}; for n = 0, 255 do bytes[#bytes+1] = string.char(n) end
		local binary = table.concat(bytes)
		local b = write("binary.bin", binary)
		local png_base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
		local png_decoded = process.run({os.getenv("POST_OPENSSL") or "openssl", "base64", "-d", "-A"},
			{stdin=png_base64, capture=true})
		assert.equal(0, png_decoded.rc, png_decoded.stderr)
		local image = write("pixel.png", png_decoded.stdout)
		local result = process.run({"himalaya", "--config", config, "message", "compose",
			"--from", "a@example.test", "--to", "b@example.test", "--subject", "offline",
			"--attach", a, "--attach", b, "--attach", image}, {stdin="body", capture=true})
		assert.equal(0, result.rc, result.stderr .. result.stdout)
		assert.truthy(result.stdout:find('filename="a b.md"', 1, true))
		assert.truthy(result.stdout:find('filename="binary.bin"', 1, true))
		assert.truthy(result.stdout:find('Content-Type: image/png', 1, true))
		assert.truthy(result.stdout:find('filename="pixel.png"', 1, true))
		local _, count = result.stdout:gsub("Content%-Disposition: attachment", "")
		assert.equal(3, count)
		local encoded = assert(result.stdout:match('filename="binary.bin".-Content%-Transfer%-Encoding: base64\r\n\r\n(.-)\r\n%-%-'))
		local decoded = process.run({os.getenv("POST_OPENSSL") or "openssl", "base64", "-d", "-A"},
			{stdin=encoded:gsub("%s", ""), capture=true})
		assert.equal(0, decoded.rc, decoded.stderr)
		assert.equal(binary, decoded.stdout)
		local encoded_image = assert(result.stdout:match('filename="pixel.png".-Content%-Transfer%-Encoding: base64\r\n\r\n(.-)\r\n%-%-'))
		local decoded_image = process.run({os.getenv("POST_OPENSSL") or "openssl", "base64", "-d", "-A"},
			{stdin=encoded_image:gsub("%s", ""), capture=true})
		assert.equal(0, decoded_image.rc, decoded_image.stderr)
		assert.equal(png_decoded.stdout, decoded_image.stdout)
		for _, path in ipairs({config,a,b,image}) do assert(uv.fs_unlink(path)) end
		for _, name in ipairs({"cur", "new", "tmp"}) do
			if uv.fs_stat(mailbox .. "/" .. name) then assert(uv.fs_rmdir(mailbox .. "/" .. name)) end
		end
		assert(uv.fs_rmdir(mailbox))
		assert(uv.fs_rmdir(root))
	end)
end)
