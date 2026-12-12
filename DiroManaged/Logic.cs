namespace DiroManaged;

public static class Calculator
{
    public static int Add(int a, int b) => checked(a + b);
}

public static class Greeter
{
    public static string Greet(string name) => $"Hello, {name}! Greetings from C#.";
}
