-- sha256.lua — pure-arithmetic SHA-256 (FIPS 180-4) for the DCS Mission Editor.
--
-- Same constraints as sha512.lua: PUC Lua 5.1, no `bit` library, every 32-bit
-- word is a non-negative double. Bitwise ops go a byte at a time through
-- 256x256 lookup tables; three-way XORs share one byte split. Used by
-- share_submit to put the prefab and image digests into the signed meta, so
-- inputs can be megabytes: pass `tick` and it is called every few blocks so a
-- coroutine can yield between editor frames.
--
--   M.digest(msg, tick) -> 32-byte binary string
--   M.hex(msg, tick)    -> 64-char lowercase hex

local M = {}

local floor = math.floor
local P32 = 4294967296

local X8, A8
local function build_tables(tick)
    local x8, a8 = {}, {}
    local x4, a4 = {}, {}
    for a = 0, 15 do
        for b = 0, 15 do
            local x, n, p, aa, bb = 0, 0, 1, a, b
            for _ = 1, 4 do
                local ab, bbit = aa % 2, bb % 2
                if ab ~= bbit then x = x + p end
                if ab == 1 and bbit == 1 then n = n + p end
                aa = (aa - ab) / 2; bb = (bb - bbit) / 2; p = p * 2
            end
            x4[a * 16 + b] = x; a4[a * 16 + b] = n
        end
    end
    for a = 0, 255 do
        local ah, al = floor(a / 16), a % 16
        for b = 0, 255 do
            local bh, bl = floor(b / 16), b % 16
            x8[a * 256 + b] = x4[ah * 16 + bh] * 16 + x4[al * 16 + bl]
            a8[a * 256 + b] = a4[ah * 16 + bh] * 16 + a4[al * 16 + bl]
        end
        if tick and a % 32 == 31 then tick() end
    end
    X8, A8 = x8, a8
end

-- a ^ b ^ c on 32-bit words.
local function xor3(a, b, c)
    local x = X8
    local r, m = 0, 1
    for _ = 1, 4 do
        local ab, bb, cb = a % 256, b % 256, c % 256
        r = r + x[x[ab * 256 + bb] * 256 + cb] * m
        a = (a - ab) / 256; b = (b - bb) / 256; c = (c - cb) / 256; m = m * 256
    end
    return r
end

-- Ch(e,f,g) = (e & f) ^ (~e & g); the two terms share no bits, so ^ is +.
local function ch(e, f, g)
    local t = A8
    local r, m = 0, 1
    for _ = 1, 4 do
        local eb, fb, gb = e % 256, f % 256, g % 256
        r = r + (t[eb * 256 + fb] + t[(255 - eb) * 256 + gb]) * m
        e = (e - eb) / 256; f = (f - fb) / 256; g = (g - gb) / 256; m = m * 256
    end
    return r
end

-- Maj(a,b,c) = (a & b) ^ (c & (a ^ b)); disjoint terms again.
local function maj(a, b, c)
    local t, x = A8, X8
    local r, m = 0, 1
    for _ = 1, 4 do
        local ab, bb, cb = a % 256, b % 256, c % 256
        r = r + (t[ab * 256 + bb] + t[cb * 256 + x[ab * 256 + bb]]) * m
        a = (a - ab) / 256; b = (b - bb) / 256; c = (c - cb) / 256; m = m * 256
    end
    return r
end

local function rotr(x, n)
    local d = 2 ^ n
    local lo = x % d
    return (x - lo) / d + lo * 2 ^ (32 - n)
end
local function shr(x, n)
    local d = 2 ^ n
    return (x - x % d) / d
end

local K = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}
local IV = {
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
}

local function put32(v)
    local d = v % 256; v = (v - d) / 256
    local c = v % 256; v = (v - c) / 256
    local b = v % 256; local a = (v - b) / 256
    return string.char(a, b, c, d)
end

local W = {}
local byte = string.byte

local function block(h, s, off)
    for t = 1, 16 do
        local a, b, c, d = byte(s, off, off + 3)
        W[t] = ((a * 256 + b) * 256 + c) * 256 + d
        off = off + 4
    end
    for t = 17, 64 do
        local w15, w2 = W[t - 15], W[t - 2]
        local s0 = xor3(rotr(w15, 7), rotr(w15, 18), shr(w15, 3))
        local s1 = xor3(rotr(w2, 17), rotr(w2, 19), shr(w2, 10))
        W[t] = (W[t - 16] + s0 + W[t - 7] + s1) % P32
    end
    local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
    for t = 1, 64 do
        local S1 = xor3(rotr(e, 6), rotr(e, 11), rotr(e, 25))
        local t1 = hh + S1 + ch(e, f, g) + K[t] + W[t]
        local S0 = xor3(rotr(a, 2), rotr(a, 13), rotr(a, 22))
        local t2 = S0 + maj(a, b, c)
        hh, g, f = g, f, e
        e = (d + t1) % P32
        d, c, b = c, b, a
        a = (t1 + t2) % P32
    end
    h[1] = (h[1] + a) % P32; h[2] = (h[2] + b) % P32
    h[3] = (h[3] + c) % P32; h[4] = (h[4] + d) % P32
    h[5] = (h[5] + e) % P32; h[6] = (h[6] + f) % P32
    h[7] = (h[7] + g) % P32; h[8] = (h[8] + hh) % P32
end

function M.digest(msg, tick)
    if not X8 then build_tables(tick) end
    msg = tostring(msg)
    local len = #msg
    local h = {}
    for i = 1, 8 do h[i] = IV[i] end
    -- Whole blocks straight from msg (no padded copy of a multi-MB string).
    local full = len - len % 64
    local n = 0
    for off = 1, full, 64 do
        block(h, msg, off)
        n = n + 1
        if tick and n % 16 == 0 then tick() end
    end
    -- Tail: remaining bytes, 0x80, zeros, 64-bit big-endian bit length.
    local bits = len * 8
    local tail = msg:sub(full + 1) .. '\128'
    tail = tail .. string.rep('\0', (56 - #tail) % 64)
        .. put32(floor(bits / P32)) .. put32(bits % P32)
    for off = 1, #tail, 64 do block(h, tail, off) end
    local out = {}
    for i = 1, 8 do out[i] = put32(h[i]) end
    return table.concat(out)
end

function M.hex(msg, tick)
    return (M.digest(msg, tick):gsub('.', function(c) return string.format('%02x', c:byte()) end))
end

return M
