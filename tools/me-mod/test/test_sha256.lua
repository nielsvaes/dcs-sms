-- test_sha256.lua — pure-Lua SHA-256 (share_submit signs these digests of the
-- prefab and images). FIPS 180-4 vectors plus padding-boundary lengths
-- checked against sha256sum.
package.path = '../lua/dcs_sms_me/?.lua;../lua/?.lua;' .. package.path

local sha256 = require('dcs_sms_me.sha256')

local failures = 0
local function check(n, ok, msg) if ok then print('PASS '..n) else print('FAIL '..n..': '..tostring(msg)); failures=failures+1 end end

local function eq(name, input, want)
    local got = sha256.hex(input)
    check(name, got == want, got)
end

eq('empty string', '', 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
eq('abc', 'abc', 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
eq('448-bit FIPS vector', 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
   '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1')
local boundary = {
    [55]  = '9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318',
    [56]  = 'b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a',
    [63]  = '7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34',
    [64]  = 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
    [65]  = '635361c48bb9eab14198e76ea8ab7f1a41685d6ad62aa9146d301d4f17eb0ae0',
    [127] = 'c57e9278af78fa3cab38667bef4ce29d783787a2f731d4e12200270f0c32320a',
    [128] = '6836cf13bac400e9105071cd6af47084dfacad4e5e302c94bfed24e013afb73e',
}
for _, n in ipairs({ 55, 56, 63, 64, 65, 127, 128 }) do
    eq(n .. ' bytes (padding boundary)', string.rep('a', n), boundary[n])
end
eq('binary bytes', '\0\255\128binary', '9d24659a5909033d191df82133169133d8a461bf114b3b495fff9bcdf1dd08e7')

check('digest is 32 raw bytes', #sha256.digest('abc') == 32)
check('one flipped byte changes the hash', sha256.hex('abd') ~= sha256.hex('abc'))
local ticks = 0
sha256.hex(string.rep('z', 64 * 40), function() ticks = ticks + 1 end)
check('tick is called on long input', ticks >= 2, ticks)

if failures > 0 then os.exit(1) end
print('All sha256 tests passed.')
