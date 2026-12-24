export const opaqueSilver = ":OpaqueSilver";
export function silverResolver(warn: (text: string) => void) {
  // Content runs at bootstrap. A player can grant permission later in that
  // session, when scripts can start but the opaque actor doesn't exist yet.
  let missing = false;
  const stock = "Obj_Rupee_Silver";
  return <T>(type: string, request: (id: string) => T): T => {
    if (type !== opaqueSilver) return request(type);
    if (missing) return request(stock);
    try {
      return request(opaqueSilver);
    } catch (error) {
      const message = String(error);
      if (!message.includes(opaqueSilver) || !message.includes("not an actor of this mod's content"))
        throw error;
      missing = true;
      warn("Using stock silver for this session. Restart after granting permissions to enable opaque silver.");
      return request(stock);
    }
  };
}
