using Godot;
using System.Collections.Generic;

namespace Cogito.Core;

// Routes input to the top eligible owner in the current viewport.
public partial class InputRouter : Node
{
    // Observers update held input state before a modal can consume the event.
    [Signal]
    public delegate void InputObservedEventHandler(InputEvent inputEvent);

    private readonly record struct Route(Callable Input, Callable UnhandledInput);

    private readonly List<Route> _routes = new();

    public override void _EnterTree()
    {
        ProcessMode = ProcessModeEnum.Always;
    }

    public override void _ExitTree()
    {
        _routes.Clear();
    }

    // Register named node methods. Godot's C# bridge drops GDScript-bound callables.
    public void Push(Callable input, Callable unhandledInput)
    {
        Remove(input);
        _routes.Add(new Route(input, unhandledInput));
    }

    public void Remove(Callable input)
    {
        for (int index = _routes.Count - 1; index >= 0; index--)
        {
            if (!_routes[index].Input.Equals(input))
                continue;

            _routes.RemoveAt(index);
            return;
        }
    }

    public override void _Input(InputEvent inputEvent)
    {
        EmitSignal(SignalName.InputObserved, inputEvent);
        Dispatch(inputEvent, unhandled: false);
    }

    public override void _UnhandledInput(InputEvent inputEvent)
    {
        Dispatch(inputEvent, unhandled: true);
    }

    private void Dispatch(InputEvent inputEvent, bool unhandled)
    {
        Viewport viewport = GetViewport();
        for (int index = _routes.Count - 1; index >= 0; index--)
        {
            Route route = _routes[index];
            if (route.Input.Target is not Node owner || !IsInstanceValid(owner) || !owner.IsInsideTree()
                || !CanCall(route.Input))
            {
                _routes.RemoveAt(index);
                continue;
            }

            if (!owner.CanProcess() || owner.GetViewport() != viewport)
                continue;

            if (!unhandled)
                route.Input.Call(inputEvent);
            else if (CanCall(route.UnhandledInput))
                route.UnhandledInput.Call(inputEvent);

            // A modal keeps ownership even when it has no callback for this phase.
            return;
        }
    }

    private static bool CanCall(Callable callback)
    {
        return callback.Target is { } target && IsInstanceValid(target)
            && callback.Method is { } method && target.HasMethod(method);
    }
}
