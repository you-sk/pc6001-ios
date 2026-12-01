#pragma once
#include <cstdint>
#include <vector>

// P6T v2 stores playback order and byte ranges in TI descriptors.
inline bool decodeTape(const uint8_t *data, size_t size, bool indexed, std::vector<uint8_t>& result) {
    if (!size || size > 16 * 1024 * 1024) return false;
    if (!indexed) { result.assign(data, data + size); return true; }
    auto u16 = [&](size_t i) -> size_t { return data[i] | (size_t(data[i+1]) << 8); };
    auto u32 = [&](size_t i) { return u16(i) | (u16(i+2) << 16); };
    if (size < 15) return false;
    size_t end = size-4, raw = u32(end);
    if (raw > end-11 || data[raw]!='P' || data[raw+1]!='6' || data[raw+2]!=2) return false;
    size_t pos = raw + 9 + u16(raw+7);
    if (pos > end-2) return false;
    pos += 2 + u16(pos);
    std::vector<uint8_t> blocks;
    for (int n=0; n<data[raw+3]; ++n, pos+=33) {
        if (pos>end || end-pos<33 || data[pos]!='T' || data[pos+1]!='I') return false;
        size_t offset=u32(pos+25), count=u32(pos+29);
        if (offset>raw || count>raw-offset || count>16*1024*1024-blocks.size()) return false;
        blocks.insert(blocks.end(),data+offset,data+offset+count);
    }
    if (blocks.empty() || pos!=end) return false;
    result.swap(blocks);
    return true;
}
