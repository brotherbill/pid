import std.stdio : write, writeln, readf;

void main()
{
	char[] name;

	write("What is your name? (then Control + C): ");
	readf(" %s", &name);

	writeln("Greetings ", name, "!");
}
