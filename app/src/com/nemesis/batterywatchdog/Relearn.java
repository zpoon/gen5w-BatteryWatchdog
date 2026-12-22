package com.nemesis.batterywatchdog;

/**
 * What the app says while the car gives no 12V level although it used to ("relearning" in
 * the monitor's status): expected after the 12V battery was replaced, disconnected or went
 * flat, and worth a look when it lasts.
 */
final class Relearn {
    private Relearn() {}

    /** The sensor usually relearns in 4 hours to a day; past two days it's more than that. */
    static final long LONG_S = 2 * 86400L;

    static boolean tooLong(long goneSince, long now) { return goneSince > 0 && now - goneSince > LONG_S; }

    static String text(boolean tooLong) {
        return tooLong
            ? "The car hasn't given a 12V level for over two days. After a battery replacement that usually takes a day at most, "
                + "so have the 12V battery and its sensor checked."
            : "The car isn't giving a 12V level. That's normal after the 12V battery was replaced, disconnected or went flat: "
                + "its sensor relearns, usually in 4 hours to a day. If none of that happened, have the 12V checked.";
    }
}
