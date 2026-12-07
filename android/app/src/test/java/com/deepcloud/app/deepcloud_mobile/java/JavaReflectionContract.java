package com.deepcloud.app.deepcloud_mobile.java;

import java.util.*;

/** Standalone JVM contract; does not claim to exercise Android DEX loading. */
public final class JavaReflectionContract {
    public static final class Fixture {
        public int value;
        public Fixture(int value) { this.value = value; }
        public int add(int x) { return value + x; }
        public static String overload(int x) { return "int:" + x; }
        public static String overload(double x) { return "double:" + x; }
        public static int sum(byte[] values) { int sum = 0; for (byte b : values) sum += b; return sum; }
        private void hidden() { }
    }

    static Map<String, Object> map(Object... pairs) {
        Map<String, Object> result = new HashMap<>();
        for (int i=0; i<pairs.length; i+=2) result.put((String)pairs[i], pairs[i+1]);
        return result;
    }
    static void check(boolean value, String reason) { if (!value) throw new AssertionError(reason); }
    static int handle(Object value) { return ((Number)((Map<?,?>)value).get("__javaRef")).intValue(); }

    public static void main(String[] args) throws Exception {
        JavaReflectionSession session = new JavaReflectionSession(JavaReflectionContract.class.getClassLoader());
        int type = handle(session.execute(map("op","load","name",Fixture.class.getName())));
        int object = handle(session.execute(map("op","construct","handle",type,"args",Arrays.asList(7))));
        check(session.execute(map("op","call","handle",object,"name","add","args",Arrays.asList(2))).equals(9), "instance call");
        check(session.execute(map("op","call","handle",type,"name","overload","args",Arrays.asList(2))).equals("int:2"), "integer overload");
        check(session.execute(map("op","call","handle",type,"name","overload","args",Arrays.asList(2.5))).equals("double:2.5"), "double overload");
        check(session.execute(map("op","call","handle",type,"name","sum","args",Arrays.asList(Arrays.asList(128,255)))).equals(-129), "signed byte array");
        session.execute(map("op","set","handle",object,"name","value","value",12));
        check(((Map<?,?>)session.execute(map("op","member","handle",object,"name","value"))).get("value").equals(12), "public field");
        boolean privateDenied=false;
        try { session.execute(map("op","member","handle",object,"name","hidden")); }
        catch (NoSuchFieldException expected) { privateDenied=true; }
        check(privateDenied,"private reflection denied");
        JavaReflectionSession other = new JavaReflectionSession(JavaReflectionContract.class.getClassLoader());
        boolean crossDenied=false;
        try { other.execute(map("op","call","handle",object,"name","add","args",Arrays.asList(1))); }
        catch (IllegalStateException expected) { crossDenied=true; }
        check(crossDenied,"cross-session references denied");
        session.close();
        boolean closed=false;
        try { session.execute(map("op","load","name","java.lang.String")); }
        catch (IllegalStateException expected) { closed=true; }
        check(closed,"closed session denied");
        other.close();
        System.out.println("Java reflection contract: 9 checks passed");
    }
}
