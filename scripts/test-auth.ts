/**
 * Verify MongoDB + admin credentials on the VPS (no browser cookies).
 * Usage: npx tsx --env-file=.env.production scripts/test-auth.ts
 */
import connectDB from "../lib/mongodb";
import User from "../models/User";
import bcrypt from "bcryptjs";
import "../models/Branch";

async function main() {
  console.log("1 connecting...");
  await connectDB();
  console.log("2 connected");

  const u = await User.findOne({ email: "admin@etg.com" }).populate("branch");
  console.log("3 user found:", Boolean(u), u?.role);

  if (!u) {
    console.log("ERROR: admin@etg.com not found — run scripts/reset-admin-password.ts");
    process.exit(1);
  }

  const ok = await bcrypt.compare("Admin@123", u.password);
  console.log("4 password ok:", ok);
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error("FAILED:", err);
  process.exit(1);
});
