-- test_shell_guard.lua — every string the ME mod hands to os.execute goes
-- through shell_guard first. Negative cases: cmd.exe metacharacters, %VAR%
-- expansion, quote breakouts, CR/LF, relative paths and look-alike PR URLs.
package.path = '../lua/dcs_sms_me/?.lua;../lua/?.lua;' .. package.path

local guard = require('dcs_sms_me.shell_guard')

-- '~' stands for a backslash in the path fixtures below.
local function P(s) return (s:gsub('~', string.char(92))) end

local failures = 0
local function check(n, ok, msg) if ok then print('PASS '..n) else print('FAIL '..n..': '..tostring(msg)); failures=failures+1 end end

-- PR links: exact shape only.
check('pr: plain PR link ok', guard.pr_url_ok('https://github.com/owner/dcs-sms-catalog/pull/42'))
check('pr: dots and underscores in names ok', guard.pr_url_ok('https://github.com/a.b_c/r-e.p_o/pull/1'))
for _, bad in ipairs({
    'https://github.com/o/r/pull/1" & calc & "',
    'https://github.com/o/r/pull/1&calc',
    'https://github.com/o/r/pull/%COMSPEC%',
    'https://github.com/o/r/pull/1 x',
    'https://github.com/o/r/pull/1\n',
    'https://github.com/o/r/pull/1\r\ncalc',
    'https://github.com/o/r/issues/1',
    'https://github.com/o/r/pull/',
    'https://github.com/o/r/pull/1/files',
    'https://github.com.evil.example/o/r/pull/1',
    'https://evil.example/github.com/o/r/pull/1',
    'http://github.com/o/r/pull/1',
    'https://github.com/o%22/r/pull/1',
    'https://github.com/o/r/pull/1^',
    'https://github.com/o/r/pull/1|x',
    'https://github.com/o/r/pull/1>x',
    'https://github.com//r/pull/1',
    'file:///C:/Windows/System32/calc.exe',
    '', 42,
}) do
    check('pr: rejects ' .. string.format('%q', tostring(bad)), not guard.pr_url_ok(bad))
end
check('pr: nil rejected', not guard.pr_url_ok(nil))

-- Other URLs: https, no % quotes spaces & | ^ < > or control chars.
check('url: plain https ok', guard.url_ok('https://example.org/path/file.json?x=1#y'))
check('url: bare host ok', guard.url_ok('https://example.org'))
for _, bad in ipairs({
    'https://example.org/a%20b', 'https://example.org/"x', "https://example.org/'x",
    'https://example.org/a b', 'https://example.org/a&b', 'https://example.org/a|b',
    'https://example.org/a^b', 'https://example.org/a<b', 'https://example.org/a>b',
    'https://example.org/a\nb', 'https://example.org/a\tb', 'http://example.org/',
    'javascript:alert(1)', 'https://', 'https:///etc', 'https://ex ample.org/',
    'https://example.org/' .. string.rep('a', 3000),
}) do
    check('url: rejects ' .. string.format('%q', bad):sub(1, 60), not guard.url_ok(bad))
end

-- Paths: absolute Windows paths without " % or control chars.
local good_paths = {
    P'C:~Users~Pilot~Saved Games~DCS~dcs-sms~identity.json',
    'D:/Prefabs/CAP',
    P'C:~Users~Pilot~Saved Games~DCS~dcs-sms~prefabs~Tom & Jerry',
    P'~~nas~share~prefabs',
}
for _, p in ipairs(good_paths) do
    check('path: ok ' .. p, guard.path_ok(p))
    check('path: quoted ' .. p, guard.quote_path(p) == '"' .. p .. '"')
end
for _, bad in ipairs({
    P'C:~x" & calc & "', P'C:~%COMSPEC%', P'C:~a%b', P'C:~a'..string.char(10)..'b', P'C:~a'..string.char(13,10)..'calc',
    P'relative~path', P'.~x', P'~x', 'CAP/Tomcats', '', '-x', 'C:', P'~~~~x', P'~~~x',
}) do
    check('path: rejects ' .. string.format('%q', bad), not guard.path_ok(bad))
    check('path: quote_path nil for ' .. string.format('%q', bad), guard.quote_path(bad) == nil)
end
check('path: non-string rejected', not guard.path_ok(nil) and not guard.path_ok({}))
check('path: overlong rejected', not guard.path_ok(P'C:~' .. string.rep('a', 1100)))

-- Every os.execute in the call sites goes through the guard.
local function read(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
for _, file in ipairs({ '../lua/dcs_sms_me/share_dialog.lua', '../lua/dcs_sms_me/context_menu.lua' }) do
    local src = read(file)
    local n = 0
    for line in src:gmatch('[^\n]*os%.execute%([^\n]*') do
        n = n + 1
        local guarded = line:find("%.%. q%)") or line:find("%.%. qtmp%)")
            or line:find("W%.pr_url") ~= nil
        check(file:match('[^/]+$') .. ' exec ' .. n .. ' guarded', guarded, line)
        check(file:match('[^/]+$') .. ' exec ' .. n .. ' adds no raw quote (PR link is pr_url_ok-checked)',
            line:find('W%.pr_url') or not line:find('"\' %.%.') , line)
    end
    check(file:match('[^/]+$') .. ' has exec sites', n > 0, n)
end
local sd = read('../lua/dcs_sms_me/share_dialog.lua')
check('share_dialog checks pr_url_ok before start', sd:find('if not guard%.pr_url_ok%(W%.pr_url%) then return end%s*os%.execute') ~= nil)

if failures > 0 then os.exit(1) end
print('All shell_guard tests passed.')
