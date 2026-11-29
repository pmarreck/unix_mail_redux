local runtime = require("herdr_watch")
describe("Herdr mail watcher", function()
	it("persists the note before wake, retries deferral, and never resends uncertainty", function()
		local state = { messages = {} }
		local now, writes, attempts, saved_path = 1000, 0, 0
		local config = { routes = {}, authorized = { ["*"] = true }, notice_retry = 300,
			terminal_authorized = { validate = true }, cooldown = 60 }
		local deps = {
			scan = function() return { { project = "validate", key = "one" } } end,
			load = function() return state end,
			save = function(_, s) state = s; saved_path = s.messages["validate\0one"].note_path end,
			agents = function() return { { cwd = "/code/validate", pane_id = "p1", agent_status = "idle", agent_session = { value = "native-one" } } } end,
			now = function() return now end, datetime = function() return "2026-09-10T17:00:00-04:00" end,
			write = function() writes = writes + 1; return "/code/validate/inbox/note.md" end,
			notify = function() return true end, report = function() end,
			wakes = function(tasks)
				local results = {}
				for key, task in pairs(tasks) do
					assert.equal(saved_path, task.note)
					assert.equal("native-one", task.session)
					assert.equal("p1", task.pane)
					attempts = attempts + 1
					results[key] = { status = attempts == 1 and "deferred" or "unconfirmed" }
				end
				return results
			end,
		}
		for _, time in ipairs({1000, 1001, 1059}) do now = time; runtime.run_once(config, deps) end
		assert.equal(1, attempts)
		now = 1060; runtime.run_once(config, deps)
		assert.equal(2, attempts)
		now = 2000; runtime.run_once(config, deps)
		assert.equal(2, attempts)
		assert.equal(1, writes)
	end)
	it("requires separate wake authorization and a unique native agent", function()
		for _, variant in ipairs({"disabled", "offline", "ambiguous", "no-native", "working"}) do
			local agents = { { cwd = "/code/validate", pane_id = "p1", agent_status = "idle", agent_session = { value = "s1" } } }
			if variant == "offline" then agents = {}
			elseif variant == "ambiguous" then agents[2] = agents[1]
			elseif variant == "no-native" then agents[1].agent_session = nil
			elseif variant == "working" then agents[1].agent_status = "working" end
			runtime.run_once({ routes = {validate = "/code/validate"}, authorized = { ["*"] = true },
				terminal_authorized = variant == "disabled" and {} or { ["*"] = true }, notice_retry = 300 }, {
				scan = function() return { {project = "validate", key = "one"} } end,
				load = function() return {messages = {}} end, save = function() end,
				now = function() return 1000 end, datetime = function() return "2026-09-10T17:00:00-04:00" end,
				agents = function() return agents end, write = function() return "/note" end,
				notify = function() return true end, report = function() end,
				wakes = function(tasks) assert.same({}, tasks); return {} end,
			})
		end
	end)
	it("does not claim delivery on a failed write, and recovers without a new email", function()
		local state = { version = 1, messages = {}, last_wake = {} }
		local attempts = 0
		local deps = {
			scan = function() return { { project = "code", key = "one" } } end,
			load = function() return state end,
			save = function(_, value) state = value end,
			agents = function() return {} end,
			now = function() return 1000 end,
			datetime = function() return "2026-09-10T16:00:00-04:00" end,
			write = function() attempts = attempts + 1; if attempts == 1 then error("EROFS") end; return "/note" end,
			notify = function() error("absent agent") end, report = function() end,
		}
		local config = { routes = { code = "/home/operator" }, authorized = { code = true }, notice_retry = 300 }
		runtime.run_once(config, deps)
		assert.is_nil(state.messages["code\0one"].bridged_at)
		runtime.run_once(config, deps)
		assert.equal(1000, state.messages["code\0one"].bridged_at)
		config.routes.code = "/new/root"
		runtime.run_once(config, deps)
		assert.equal(3, attempts)
	end)

	it("honors authorization and retries a toast at its injected deadline", function()
		local state = { version = 1, messages = {}, last_wake = {} }
		local now, notices = 1000, 0
		local deps = {
			scan = function() return { { project = "code", key = "one" } } end,
			load = function() return state end, save = function(_, value) state = value end,
			agents = function() return { { name = "code", cwd = "/home/operator" } } end,
			now = function() return now end,
			write = function() error("unauthorized bridge") end,
			notify = function() notices = notices + 1; return true end,
			report = function() end,
		}
		local config = { routes = {}, authorized = {}, notice_retry = 300 }
		for _, time in ipairs({ 1000, 1299, 1300 }) do now = time; runtime.run_once(config, deps) end
		assert.equal(2, notices)
		assert.is_nil(state.messages["code\0one"].bridged_at)
	end)
	it("persists delivery separately from a failed toast and retries only the toast", function()
		local state = { version = 1, messages = {}, last_wake = {} }
		local writes, notices = 0, 0
		local deps = {
			scan = function() return { { project = "validate", key = "one" } } end,
			load = function() return state end,
			save = function(_, value) state = value end,
			agents = function() return { { cwd = "/code/validate", pane_id = "p1" } } end,
			now = function() return 1000 end,
			datetime = function() return "2026-09-10T16:00:00-04:00" end,
			write = function() writes = writes + 1; return "/note" end,
			notify = function() notices = notices + 1; return notices > 1 end,
			report = function() end,
		}
		local config = { routes = {}, authorized = { ["*"] = true }, notice_retry = 300 }
		runtime.run_once(config, deps)
		runtime.run_once(config, deps)
		runtime.run_once(config, deps)
		assert.equal(1, writes)
		assert.equal(2, notices)
		assert.equal(1000, state.messages["validate\0one"].bridged_at)
	end)
	it("does not deliver to an ambiguous root or touch a terminal at any lifecycle state", function()
		for _, status in ipairs({ "idle", "done", "working", "blocked", "unknown" }) do
			local called = false
			runtime.run_once({ routes = {}, authorized = { ["*"] = true }, notice_retry = 300 }, {
				scan = function() return { { project = "validate", key = "one" } } end,
				load = function() return { version = 1, messages = {}, last_wake = {} } end,
				save = function() end, now = function() return 1000 end,
				agents = function() return {
					{ cwd = "/a/validate", agent_status = status },
					{ cwd = "/b/validate", agent_status = status },
				} end,
				write = function() called = true end, notify = function() called = true end,
				report = function() end,
			})
			assert.is_false(called)
		end
	end)
	it("retains legacy state without letting a tmux wake suppress the new bridge", function()
		local count = 0
		runtime.run_once({ routes = { code = "/home/operator" }, authorized = { code = true }, notice_retry = 300 }, {
			scan = function() return { { project = "code", key = "one" } } end,
			load = function() return { version = 1, messages = { ["code\0one"] = { woken_at = 900 } }, last_wake = {} } end,
			save = function() end, now = function() return 1000 end,
			datetime = function() return "2026-09-10T16:00:00-04:00" end,
			agents = function() return {} end,
			write = function() count = count + 1; return "/note" end,
			notify = function() error("no server agent; no toast") end,
			report = function() end,
		})
		assert.equal(1, count)
	end)
	it("lists agents from both servers; a failing server drops only its own", function()
		local calls, outputs = {}, {}
		local function run(argv)
			calls[#calls + 1] = table.concat(argv, " ")
			return outputs[argv[1]] or { rc = 1, stdout = "" }
		end
		outputs.herdr = { rc = 0, stdout = '{"result":{"agents":[{"cwd":"/code/a","pane_id":"p1"}]}}' }
		outputs.hc = { rc = 0, stdout = '{"terminals":[{"address":"t5","state":"live","agent":"codex","status":"idle","cwd":"/code/b","where":"b / AI"}]}' }
		local both = runtime.list_agents({ herdr = "herdr", hc = "hc" }, run)
		assert.same({ "herdr agent list", "hc ls --json" }, calls)
		assert.same({ { cwd = "/code/a", pane_id = "p1" },
			{ cwd = "/code/b", name = "b", agent_status = "idle", hc_terminal = "t5" } }, both)
		outputs.herdr = { rc = 1, stdout = "" }
		assert.same({ { cwd = "/code/b", name = "b", agent_status = "idle", hc_terminal = "t5" } },
			runtime.list_agents({ herdr = "herdr", hc = "hc" }, run))
		outputs.herdr = { rc = 0, stdout = '{"result":{"agents":[{"cwd":"/code/a"}]}}' }
		outputs.hc = { rc = 0, stdout = "not json" }
		assert.same({ { cwd = "/code/a" } }, runtime.list_agents({ herdr = "herdr", hc = "hc" }, run))
		calls = {}
		runtime.list_agents({ herdr = "herdr" }, run)
		assert.same({ "herdr agent list" }, calls)
	end)
	it("finds herdr-core agents by space and folder, never shells or finished terminals", function()
		local agents = runtime.hc_agents({ terminals = {
			{ address = "t5", state = "live", agent = "codex", status = "idle", cwd = "/code/validate", where = "validate / AI" },
			{ address = "t6", state = "live", agent = "bash", cwd = "/code/validate", where = "validate / CLI" },
			{ address = "t7", state = "finished", agent = "claude-code", cwd = "/code/old", where = "old / AI" },
			{ address = "t8", state = "live", agent = "claude-code", status = "working", cwd = "/code/x" },
		} })
		assert.same({
			{ cwd = "/code/validate", name = "validate", agent_status = "idle", hc_terminal = "t5" },
			{ cwd = "/code/x", agent_status = "working", hc_terminal = "t8" },
		}, agents)
		assert.same({}, runtime.hc_agents(nil))
		assert.same({}, runtime.hc_agents({ terminals = "nope" }))
	end)
	it("wakes an idle herdr-core agent by terminal, once per note, never while it works", function()
		local state, attempts, status = { messages = {} }, {}, "idle"
		local deps = {
			scan = function() return { { project = "validate", key = "one" } } end,
			load = function() return state end, save = function(_, s) state = s end,
			agents = function() return { { cwd = "/code/validate", name = "validate", agent_status = status, hc_terminal = "t5" } } end,
			now = function() return 1000 end, datetime = function() return "2026-11-28T14:00:00-05:00" end,
			write = function() return "/code/validate/inbox/note.md" end,
			notify = function() return true end, report = function() end,
			wakes = function(tasks)
				local results = {}
				for key, task in pairs(tasks) do
					attempts[#attempts + 1] = task
					results[key] = { status = "submitted" }
				end
				return results
			end,
		}
		local config = { routes = {}, authorized = { ["*"] = true }, terminal_authorized = { ["*"] = true }, notice_retry = 300 }
		status = "working"; runtime.run_once(config, deps)
		assert.equal(0, #attempts)
		status = "idle"; runtime.run_once(config, deps)
		assert.equal(1, #attempts)
		assert.same({ key = "/code/validate/inbox/note.md\0hc:t5", hc_terminal = "t5",
			note = "/code/validate/inbox/note.md", project = "validate" }, attempts[1])
		runtime.run_once(config, deps)
		assert.equal(1, #attempts)
	end)
	it("reports unrouted and ambiguous mailboxes with rate limiting, then clears on delivery", function()
		local state = { version = 1, messages = {}, last_wake = {} }
		local now, reports, writes = 1000, {}, 0
		local deliveries = { { project = "elm-compiler", key = "one" } }
		local current_agents = {}
		local deps = {
			scan = function() return deliveries end,
			load = function() return state end,
			save = function(_, s) state = s end,
			agents = function() return current_agents end,
			now = function() return now end,
			datetime = function() return "2026-11-29T10:15:00-05:00" end,
			write = function() writes = writes + 1; return "/code/elm-compiler/inbox/note.md" end,
			notify = function() return true end,
			report = function(msg) reports[#reports + 1] = msg end,
		}
		local config = { routes = {}, authorized = { ["*"] = true }, notice_retry = 300 }

		-- First poll with no agent and no route logs deferral and records state.
		runtime.run_once(config, deps)
		assert.equal(1, #reports)
		assert.matches("elm%-compiler", reports[1])
		assert.matches("no Herdr agent or mailboxRoutes", reports[1])
		assert.matches("1 unread", reports[1])
		assert.equal(1000, state.messages["elm-compiler\0one"].unrouted_reported_at)
		assert.equal("no_route", state.messages["elm-compiler\0one"].unrouted_reason)

		-- Rate-limited until notice_retry elapses.
		now = 1299; runtime.run_once(config, deps)
		assert.equal(1, #reports)

		-- Repeats once notice_retry elapses.
		now = 1300; runtime.run_once(config, deps)
		assert.equal(2, #reports)

		-- Reason change to ambiguous reports immediately without waiting for notice_retry.
		current_agents = {
			{ cwd = "/a/elm-compiler", hc_terminal = "t1" },
			{ cwd = "/b/elm-compiler", hc_terminal = "t2" },
		}
		now = 1310; runtime.run_once(config, deps)
		assert.equal(3, #reports)
		assert.matches("ambiguous", reports[3])
		assert.equal("ambiguous", state.messages["elm-compiler\0one"].unrouted_reason)

		-- A second unread message arriving while unrouted reports immediately with new count.
		deliveries = {
			{ project = "elm-compiler", key = "one" },
			{ project = "elm-compiler", key = "two" },
		}
		now = 1320; runtime.run_once(config, deps)
		assert.equal(4, #reports)
		assert.matches("2 unread", reports[4])

		-- Once an unambiguous agent appears, notice is delivered and unrouted fields clear.
		current_agents = { { cwd = "/code/elm-compiler", name = "elm-compiler", hc_terminal = "t11" } }
		now = 1330; runtime.run_once(config, deps)
		assert.equal(1, writes)
		assert.equal(1330, state.messages["elm-compiler\0one"].bridged_at)
		assert.is_nil(state.messages["elm-compiler\0one"].unrouted_reported_at)
		assert.is_nil(state.messages["elm-compiler\0one"].unrouted_reason)

		-- If the agent later exits, already-bridged messages do not trigger unrouted logs.
		local count_before_exit = #reports
		current_agents = {}
		now = 2000; runtime.run_once(config, deps)
		assert.equal(count_before_exit, #reports)
	end)
end)
