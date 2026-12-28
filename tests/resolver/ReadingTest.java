package com.nemesis.batterywatchdog;

public class ReadingTest {
    static void eq(String got, String want) { if (!got.equals(want)) throw new AssertionError("got: " + got + "\nwant: " + want); }
    static void has(String got, String part) { if (!got.contains(part)) throw new AssertionError("got: " + got + "\nwithout: " + part); }

    public static void main(String[] a) {
        eq(Reading.say("Result: Parcel(00000000 00000053   '....S...')"), "Sensor now: 83%   (raw 00000053)");
        String none = Reading.say("Result: Parcel(00000000 ffffffff   '........')");   // #40: it said 4294967295%
        has(none, "no value"); has(none, "ffffffff");
        if (none.contains("%")) throw new AssertionError(none);
        has(Reading.say("Result: Parcel(00000000 00000000   '........')"), "no value");
        has(Reading.say("Result: Parcel(00000000 000000ff   '........')"), "not a level");
        eq(Reading.say("service: Service tm_hscan_service does not exist"), "service: Service tm_hscan_service does not exist");
        eq(Reading.say("Result: Parcel(ffffffff 00000001   '........')"), "Result: Parcel(ffffffff 00000001   '........')");
        eq(Reading.flag(""), "not read"); eq(Reading.flag("4294967295"), "no value"); eq(Reading.flag("-1"), "no value"); eq(Reading.flag("1"), "1");
        eq(Reading.converter("", "", ""), "not read");
        eq(Reading.converter("1", "42", "1"), "charging the 12V yes, total 42, car READY yes");
        eq(Reading.converter("0", "-1", ""), "charging the 12V no, total no value, car READY not read");
        System.out.println("reading ok");
    }
}
