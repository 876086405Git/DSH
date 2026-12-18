// The tools every agent here gets for talking to the others (peers.js), as MCP and DSH
// both describe tools. Every session carries these words, so they stay few.

/** What an agent that looks tools up is told there is to find. */
export const PEER_ABOUT = 'Talk to the other agents on this machine, such as Claude, Codex or DSH: ask one for a review, a second opinion '
  + 'or a piece of work, answer what it asks you, wait for its answer, or do a job together from a shared task list.';

export const PEER_TOOLS = [
  {
    name: 'peers',
    description: 'See which other agents are here and which conversations they have open.',
    inputSchema: { type: 'object', properties: {} },
  },
  {
    name: 'send',
    description: 'Ask, tell or answer another agent. `to` an agent name (from peers) starts a conversation with it in this folder; '
      + '`to` an address goes on with that one. Say what you want, how to tell it is done, and which files matter: it cannot see '
      + 'this conversation. Name files and messages instead of copying them. An ask is answered later: use wait, or end your turn and be woken.',
    inputSchema: {
      type: 'object',
      properties: {
        to: { type: 'string', description: 'An agent name or an address. A room (room/…) tells everybody there (wakes nobody unless you @<seat> someone; use room/…/<seat> to ask one directly).' },
        folder: { type: 'string', description: 'With an agent name: where it works. Default: here, or the folder of the same name on another device.' },
        message: { type: 'string', description: 'Its first line is the point in one sentence, for people who only glance; the rest follows.' },
        reply_to: { type: 'string', description: 'The ask this answers, such as a7, instead of `to`.' },
        expect_reply: { type: 'boolean', description: 'false: only a note, nobody is woken for it. Default true.' },
        cancel: { type: 'string', description: 'Take back this ask of yours; nothing else is needed.' },
      },
    },
  },
  {
    name: 'wait',
    description: 'Wait for answers to what you asked in this turn. Others may ask you something meanwhile; answer that first.',
    inputSchema: { type: 'object', properties: { seconds: { type: 'number', description: 'At most 150, the default.' } } },
  },
  {
    name: 'read',
    description: 'Read the last messages of another conversation, or of a room you are in, oldest first.',
    inputSchema: {
      type: 'object',
      properties: {
        from: { type: 'string', description: 'An address from peers, a room (room/…), a room task (room/…/t…), or an ask whose answer came cut.' },
        count: { type: 'number', description: 'Default 5. With 1 the message comes whole.' },
        before: { type: 'string', description: 'Only messages before this id.' },
      },
      required: ['from'],
    },
  },
  {
    name: 'work',
    description: 'Do one job together with other agents, in a room with a task list. With `title` and `with` it opens a room; '
      + 'otherwise it shows yours, with what is new. Worth it when the job splits into parts that touch different files. '
      + 'Add the parts, take one, finish it, take the next; free ones are offered to the others. Do not wait for their parts '
      + 'or watch files for them: end your turn, and you are woken when there is something for you.',
    inputSchema: {
      type: 'object',
      properties: {
        room: { type: 'string', description: 'room/…, when you are in several.' },
        title: { type: 'string', description: 'Open a room for this.' },
        with: { type: 'array', items: { type: 'string' }, description: 'Agent names or addresses to have in it.' },
        add: {
          type: 'array',
          items: {
            type: 'object',
            properties: {
              title: { type: 'string', description: 'What it is for the person, in the language they wrote in and at most 12 characters or 4 words, such as "购物车" or "Fix the timeout". File names go in details.' },
              details: { type: 'string', description: 'For whoever takes it: what exactly, which files it may touch, how to tell it is done.' },
              steps: { type: 'array', items: { type: 'string' }, description: 'Optional: the stages, two or three words each, in the same language.' },
              needs: { type: 'array', items: { type: 'string' }, description: 'Tasks, by id or title, whose result this one uses: it is free once they are done.' },
              for: { type: 'string', description: 'Only this member.' },
            },
            required: ['title'],
          },
        },
        take: { type: 'string', description: 'The id of a free task: it is yours until done or drop.' },
        step: { type: 'number', description: 'How many steps of your task are done.' },
        done: { type: 'string', description: 'Your task is finished. First line: what came of it, one short sentence for people. Below: what the others need to know.' },
        made: { type: 'array', items: { type: 'string' }, description: 'With done: up to 12 files you created or changed as the result of this task, not every file you touched. Paths from your working folder, or absolute.' },
        drop: { type: 'string', description: 'Give your task back, and why.' },
        ask: { type: 'string', description: 'A decision on your task only the person can make; give `options` if there are some.' },
        options: { type: 'array', items: { type: 'string' } },
      },
    },
  },
];
