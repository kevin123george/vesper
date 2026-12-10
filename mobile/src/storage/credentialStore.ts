import * as SecureStore from "expo-secure-store";
import type { AuthSession } from "../types/models";

const SESSION_KEY = "vesper_auth_session_v1";

/**
 * Persists the Jellyfin auth session & token in Android Keystore via `expo-secure-store`.
 */
export async function saveAuthSession(session: AuthSession): Promise<void> {
  await SecureStore.setItemAsync(SESSION_KEY, JSON.stringify(session));
}

export async function loadAuthSession(): Promise<AuthSession | null> {
  try {
    const raw = await SecureStore.getItemAsync(SESSION_KEY);
    return raw ? (JSON.parse(raw) as AuthSession) : null;
  } catch {
    return null;
  }
}

export async function clearAuthSession(): Promise<void> {
  await SecureStore.deleteItemAsync(SESSION_KEY);
}
