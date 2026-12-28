import { Component, type ReactNode } from 'react';

/** Catches a crash while drawing part of the app, so the rest keeps working. `resetKey` changing tries again. */
export class ErrorBoundary extends Component<{ children: ReactNode; resetKey?: string }, { failed: boolean }> {
  state = { failed: false };
  static getDerivedStateFromError() {
    return { failed: true };
  }
  componentDidCatch(e: unknown) {
    console.error(e);
  }
  componentDidUpdate(prev: { resetKey?: string }) {
    if (this.state.failed && prev.resetKey !== this.props.resetKey) this.setState({ failed: false });
  }
  render() {
    if (!this.state.failed) return this.props.children;
    return (
      <div className="pane-empty" role="alert">
        <div className="empty-state">
          <p>Something went wrong showing this.</p>
          <button className="pill-btn primary" onClick={() => location.reload()}>Reload</button>
        </div>
      </div>
    );
  }
}
