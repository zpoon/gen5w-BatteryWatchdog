package com.nemesis.batterywatchdog;

/** What "Read sensor now" says about the car's answer. Plain Java, so tests/test_resolver.sh can run it. */
final class Reading {
    private Reading() { }

    /**
     * reply: what `service call` printed for getBatSoc. A level is 1-100. -1 (ffffffff) and 0 are the car's "no
     * value": the sensor hasn't reported, or the car is off. As a plain number -1 read "4294967295%" (#40).
     */
    static String say(String reply) {
        int i = reply.indexOf("Parcel(");
        if (i < 0) return reply;
        String[] w = reply.substring(i + 7).trim().split("\\s+");
        if (w.length < 2 || !"00000000".equals(w[0])) return reply;
        int v;
        try { v = (int) Long.parseLong(w[1], 16); } catch (NumberFormatException e) { return reply; }
        if (v >= 1 && v <= 100) return "Sensor now: " + v + "%   (raw " + w[1] + ")";
        if (v == 0 || v == -1) return "Sensor now: no value from the car (raw " + w[1] + "). Try again with the car fully on.";
        return "Sensor now: not a level (raw " + w[1] + ")";
    }

    /**
     * The 12V converter (part of the ICCU) for Diagnostics: whether the car says it's charging the 12V, and its energy
     * total, which seems to count in 10 Wh. Only shown and logged for now: not yet seen on a car with a failed one.
     */
    static String converter(String on, String sum, String ready) {
        if ((on + sum + ready).length() == 0) return "not read";
        return "charging the 12V " + yes(on) + ", total " + flag(sum) + ", car READY " + yes(ready);
    }

    private static String yes(String v) { return "1".equals(v) ? "yes" : "0".equals(v) ? "no" : flag(v); }

    /** a flag as the monitor last logged it: -1 is no answer, nothing is not read */
    static String flag(String v) { return v == null || v.length() == 0 ? "not read" : v.equals("-1") || v.equals("4294967295") ? "no value" : v; }
}
