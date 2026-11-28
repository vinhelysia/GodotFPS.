using Godot;

namespace Cogito.Tests;

public partial class MixedLanguageProbe : Node
{
    [Export]
    public int Factor { get; set; } = 2;

    [Signal]
    public delegate void CompletedEventHandler(int result);

    public int Multiply(int value)
    {
        int result = value * Factor;
        EmitSignal(SignalName.Completed, result);
        return result;
    }
}
