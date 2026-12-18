import std.stdio     : writeln, File;
import std.string    : strip;
import std.exception : ErrnoException;
import std.algorithm.searching : canFind;

string readFailureReasonBrief(string fullReason)
{
	// canFind returns true when fullReason contains the given substring.
	if (fullReason.canFind("No such file or directory"))
	{
		return "File not found.";
	}
	if (fullReason.canFind("Permission denied") || fullReason.canFind("Access is denied"))
	{
		return "Access denied.";
	}
	if (fullReason.canFind("Is a directory"))
	{
		return "Path points to a directory, not a file.";
	}

	return "File open/read failed.";
}

void readFailureReason(string operation, string fileName, string fullReason)
{
	writeln(operation, " failed for file '", fileName, "'.");
	writeln("Brief: ", readFailureReasonBrief(fullReason));
	writeln("Details: ", fullReason);
}

void readAndPrintFile(string fileName)
{
	try
	{
		File file = File(fileName, "r");
		scope (exit) file.close();

		writeln("File opened successfully: ", file.name);
		while (!file.eof)
		{
			string line = strip(file.readln);
			writeln("read line -> |", line, '|');
		}
	}
	catch (ErrnoException ex)
	{
		readFailureReason("Open/read operation", fileName, ex.msg);
	}
	catch (Exception ex)
	{
		readFailureReason("Unexpected operation", fileName, ex.msg);
	}
}

void main()
{
	string fileName = "student_records.txt";
	readAndPrintFile(fileName);
}
