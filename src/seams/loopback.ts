/**
 * The host in every URL Studio requests. Studio refuses `127.0.0.1` from a
 * plugin as a private address; the listeners themselves stay on it.
 */
export const STUDIO_LOOPBACK = "localhost";
