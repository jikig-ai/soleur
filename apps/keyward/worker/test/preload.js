// bun test preload (bunfig.toml in apps/keyward/worker).
import { installNetworkGuard } from "./no-network.js";

installNetworkGuard();
