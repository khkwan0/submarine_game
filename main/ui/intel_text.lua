-- Reusable typewriter & multi-page intel text controller for briefing UIs.
local M = {}

local DEFAULT_CHAR_DELAY = 0.045

local function get_page_text(pages, page_index)
	local page = pages and pages[page_index]
	if not page then
		return ""
	end
	if type(page) == "table" then
		return table.concat(page, "\n")
	end
	return tostring(page)
end

local function cancel_timer(state)
	if state.type_timer then
		timer.cancel(state.type_timer)
		state.type_timer = nil
	end
end

function M.new(opts)
	local state = {
		pages = opts.pages or {},
		text_node = opts.text_node,
		next_btn = opts.next_btn,
		next_label = opts.next_label,
		back_btn = opts.back_btn,
		sound_url = opts.sound_url,
		char_delay = opts.char_delay or DEFAULT_CHAR_DELAY,
		next_text = opts.next_text or "NEXT",
		final_text = opts.final_text or "DIVE / ENGAGE",
		page_index = 1,
		active = false,
		ready_for_final = false,
		type_timer = nil,
	}

	local function has_next()
		return state.page_index < #state.pages
	end

	local function update_buttons(typing_done)
		local more = has_next()
		if state.next_label then
			gui.set_text(state.next_label, more and state.next_text or state.final_text)
		end
		if state.next_btn then
			gui.set_enabled(state.next_btn, true)
		end
		if state.back_btn then
			gui.set_enabled(state.back_btn, state.page_index > 1)
		end
	end

	local function type_current_page()
		cancel_timer(state)
		local full_text = get_page_text(state.pages, state.page_index)
		state.active = true
		state.ready_for_final = not has_next()
		update_buttons(state.ready_for_final)

		if not state.text_node then
			state.ready_for_final = true
			update_buttons(true)
			return
		end

		local index = 0
		local total = #full_text
		gui.set_text(state.text_node, "")

		local function step()
			state.type_timer = nil
			if not state.active then
				return
			end
			if index >= total then
				state.ready_for_final = true
				update_buttons(true)
				return
			end

			index = index + 1
			local ch = string.sub(full_text, index, index)
			gui.set_text(state.text_node, string.sub(full_text, 1, index))
			if state.sound_url and ch ~= " " and ch ~= "\n" then
				sound.play(state.sound_url)
			end

			local delay = state.char_delay
			if ch == "\n" then
				delay = state.char_delay * 4.0
			elseif ch == "." or ch == ":" then
				delay = state.char_delay * 3.0
			end

			state.type_timer = timer.delay(delay, false, step)
		end

		state.type_timer = timer.delay(state.char_delay, false, step)
	end

	function state:start(page_index)
		state.page_index = page_index or 1
		type_current_page()
	end

	function state:next_page()
		if not has_next() then
			return false
		end
		cancel_timer(state)
		state.page_index = state.page_index + 1
		type_current_page()
		return true
	end

	function state:prev_page()
		if state.page_index <= 1 then
			return false
		end
		cancel_timer(state)
		state.page_index = state.page_index - 1
		type_current_page()
		return true
	end

	function state:skip_to_last()
		cancel_timer(state)
		state.page_index = math.max(1, #state.pages)
		if state.text_node then
			gui.set_text(state.text_node, get_page_text(state.pages, state.page_index))
		end
		state.active = true
		state.ready_for_final = true
		update_buttons(true)
	end

	function state:cancel()
		cancel_timer(state)
		if state.sound_url then
			sound.stop(state.sound_url)
		end
		state.active = false
		state.ready_for_final = false
	end

	function state:has_next()
		return has_next()
	end

	return state
end

return M
