-- shell_guard.lua — checks for every string the ME mod passes to os.execute.
--
-- os.execute goes through cmd.exe. Inside double quotes cmd still expands
-- %VAR% and a stray quote ends the quoted span, after which & | < > ^ run
-- commands. So every URL or path is checked here first, and a call site that
-- gets false does nothing.
--
--   M.pr_url_ok(s) -> true for https://github.com/<owner>/<repo>/pull/<n> only
--   M.url_ok(s)    -> true for an https URL with no % " ' space & | ^ < > or
--                     control characters
--   M.path_ok(s)   -> true for an absolute Windows path (C:\... or \\server\...)
--                     with no " % or control characters. Spaces, & and ^ are
--                     fine inside the quotes the call sites add; < > | can't
--                     occur in Windows file names.
--   M.quote_path(s) -> '"' .. s .. '"', or nil if path_ok(s) is false

local M = {}

local PR_URL = '^https://github%.com/[%w%-_%.]+/[%w%-_%.]+/pull/%d+$'

function M.pr_url_ok(s)
    return type(s) == 'string' and s:match(PR_URL) ~= nil
end

function M.url_ok(s)
    if type(s) ~= 'string' or #s > 2048 then return false end
    if not s:match('^https://[%w%-%.]+[/:?#]') and not s:match('^https://[%w%-%.]+$') then
        return false
    end
    -- %c covers CR, LF, tab and the rest of the control range.
    return s:find('[%%"\'%s&|%^<>%c]') == nil
end

function M.path_ok(s)
    if type(s) ~= 'string' or s == '' or #s > 1024 then return false end
    local c = string.char(92)   -- backslash
    if not (s:match('^%a:[/' .. c .. ']') or s:match('^' .. c .. c .. '[^/' .. c .. ']')) then
        return false
    end
    return s:find('["%%%c]') == nil
end

function M.quote_path(s)
    if not M.path_ok(s) then return nil end
    return '"' .. s .. '"'
end

return M
