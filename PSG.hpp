#pragma once
#include "device/ay8910.h"

// Machine handles the PSG's two parallel ports for joystick input.
class SoundChip final : public cAY8910 {
public:
    static constexpr unsigned sampleRate = 48000;
    SoundChip() {
        SetVolumeTable(100);
        InitMod(1996800, sampleRate);
    }
    void write(BYTE index, BYTE value) {
        WriteReg(0, index);
        WriteReg(1, value);
    }
    float sample() {
        float input = Update1Sample() / (3.f * 32768.f);
        // Remove the unipolar chip output's DC component before playback.
        filtered = input - previous + 0.9974f * filtered;
        previous = input;
        return filtered;
    }
private:
    float previous = 0, filtered = 0;
    BYTE PortAread() override { return 0xff; }
    void PortBwrite(BYTE) override {}
    void PreWriteReg() override {}
};
