package com.nemesis.batterywatchdog;

/**
 * What the app says when the main battery is low: while parked, the car then may not top up the 12V from it.
 * The owner's manual only says it depends on the high-voltage battery's condition. Owners report 20 %, and 10 %
 * after an update, so nothing here says it's certain. With a 12V warning it's said from 20 %, alone only from 10 %.
 */
final class LowMain {
    private LowMain() {}

    static final int LOW10 = 200, VERY_LOW10 = 100;   // tenths of a percent; svc/watchdog.sh, MAIN_LOW

    /** null: nothing to say */
    static String text(int hv10, boolean warned) {
        if (hv10 <= 0 || hv10 >= (warned ? LOW10 : VERY_LOW10)) return null;
        return "Main battery " + hv10 / 10 + "." + hv10 % 10 + "%: plug in when you can. This low, the car may not recharge the 12V while it's parked.";
    }
}
