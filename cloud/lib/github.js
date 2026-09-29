// The vault, as GitHub holds it.
//
// Reads and writes through the Contents API rather than cloning: a serverless function has
// no disk worth keeping and a vault of Markdown is small enough to list on demand.

const API = "https://api.github.com";

export class Vault {
  constructor({ repo, token, branch = "main" }) {
    this.repo = repo;
    this.token = token;
    this.branch = branch;
  }

  async request(path, options = {}) {
    const response = await fetch(`${API}${path}`, {
      ...options,
      headers: {
        Authorization: `Bearer ${this.token}`,
        Accept: "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        ...(options.headers || {}),
      },
    });
    if (!response.ok) {
      const detail = await response.text();
      throw new Error(`GitHub ${response.status}: ${detail.slice(0, 200)}`);
    }
    return response.json();
  }

  /// Every note path in the vault, from one tree read rather than a walk.
  async notePaths() {
    const tree = await this.request(
      `/repos/${this.repo}/git/trees/${this.branch}?recursive=1`,
    );
    return tree.tree
      .filter((entry) => entry.type === "blob")
      .map((entry) => entry.path)
      .filter((path) => path.startsWith("notes/") && path.endsWith(".md"))
      // The trash is deliberately out of sight, the same as it is in the app.
      .filter((path) => !path.split("/").some((part) => part.startsWith(".")));
  }

  async read(path) {
    const file = await this.request(
      `/repos/${this.repo}/contents/${encodeURI(path)}?ref=${this.branch}`,
    );
    return {
      text: Buffer.from(file.content, "base64").toString("utf8"),
      sha: file.sha,
    };
  }

  async write(path, text, message, sha) {
    return this.request(`/repos/${this.repo}/contents/${encodeURI(path)}`, {
      method: "PUT",
      body: JSON.stringify({
        message,
        content: Buffer.from(text, "utf8").toString("base64"),
        branch: this.branch,
        ...(sha ? { sha } : {}),
      }),
    });
  }

  async remove(path, message, sha) {
    return this.request(`/repos/${this.repo}/contents/${encodeURI(path)}`, {
      method: "DELETE",
      body: JSON.stringify({ message, sha, branch: this.branch }),
    });
  }

  async exists(path) {
    try {
      await this.read(path);
      return true;
    } catch {
      return false;
    }
  }
}
