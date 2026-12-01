#pragma once
#include "Machine.hpp"

// mkII display: separate attribute and pixel planes, 40 bytes per scanline.
inline BYTE mkIIPixel(const Machine& m,unsigned x,unsigned y) {
    static constexpr BYTE palette[2][16] = {
        {0,4,1,5,2,6,3,7,8,12,9,13,10,14,11,15},
        {10,11,12,9,15,14,13,1,10,11,12,9,15,14,13,1}
    };
    unsigned base=m.page62();
    if (m.crt & 4) {
        unsigned cell=(y/10)*40+x/8;
        BYTE attr=m.memory[base+cell];
        unsigned code=m.memory[base+1024+cell]+((attr&128)?256:0);
        bool ink=m.font62[code*16+y%10] & (128>>(x%8));
        return 9+(ink ? (attr&15) : ((attr>>4)&7)|((m.css&2)<<2));
    }
    unsigned offset=y*40+x/8;
    BYTE a=m.memory[base+offset], b=m.memory[base+8192+offset];
    unsigned index;
    if (m.crt & 8) {
        unsigned shift=6-(x%8 & 6);
        index=(((b>>shift)&3)<<2)|((a>>shift)&3);
    } else {
        unsigned shift=7-x%8;
        index=((m.css&3)<<2)|(((b>>shift)&1)<<1)|((a>>shift)&1);
    }
    return 9+palette[(m.css>>2)&1][index];
}

// Standard MC6847 text, semigraphics, and uniform bitmap modes.
inline BYTE videoPixel(const Machine& m, unsigned x, unsigned y) {
    auto base = m.videoBase;
    auto cell = y/12 * 32 + x/8;
    auto attr = m.memory[base + cell];
    auto modeAttr = m.memory[base];
    if (modeAttr & 128) {
        unsigned mode = ((modeAttr >> 2)&4) | ((modeAttr >> 1)&2) | ((modeAttr >> 3)&1);
        unsigned w = mode == 0 ? 64 : mode == 7 ? 256 : 128;
        static const unsigned heights[] = {64,64,96,192,64,96,192,192};
        unsigned index = (y * heights[mode] / 192) * w + x*w/256;
        bool mono = mode >= 4;
        unsigned perByte = mono ? 8 : 4;
        BYTE data = m.memory[base+512+index/perByte];
        if (mono) return (data & (128 >> (index%8))) ? (modeAttr & 2 ? 5 : 1) : 0;
        return 1 + ((modeAttr & 2) ? 4 : 0) + ((data >> (6-2*(index%4))) & 3);
    }
    BYTE code = m.memory[base+512+cell];
    if (attr & 64) {
        bool six = attr & 32;
        unsigned block = (six ? 5 - 2*((y%12)/4) : 3 - 2*((y%12)/6)) - (x%8)/4;
        if (!(code & (1 << block))) return 0;
        return 1 + (six ? ((attr & 2)*2 + (code>>6)) : ((code>>4)&7));
    }
    bool ink = m.font[16*code+y%12] & (128 >> (x%8));
    return (ink != bool(attr&1)) ? 0 : (attr & 2 ? 8 : 1);
}
