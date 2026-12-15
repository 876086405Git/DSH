export class AgentError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}
