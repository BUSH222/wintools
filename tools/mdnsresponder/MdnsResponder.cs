// MdnsResponder.cs - minimal multicast-DNS responder for a Windows host.
//
// Answers A queries for the names given on the command line (e.g. "imac-windows.local")
// plus "<computername>.local" as an alias, with the local LAN IPv4 address that is on
// the querier's subnet (resolved on every query, so DHCP changes are fine).
//
// Build: csc /target:winexe /out:mdnsresponder.exe /win32manifest:..\snap.manifest MdnsResponder.cs
// Run:   mdnsresponder.exe imac-windows.local
// Log:   %LOCALAPPDATA%\mdnsresponder.log
//
// Protocol notes: binds 0.0.0.0:5353 with SO_REUSEADDR (Steam's steamwebhelper and the
// Windows DNS client may already hold 5353), joins 224.0.0.251 on each eligible IPv4
// interface, replies unicast when the QU bit is set or the query came from a port other
// than 5353, otherwise multicasts the answer to 224.0.0.251:5353. A record, TTL 120.

using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Threading;

static class Program
{
    static string[] Names;
    static readonly string LogPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "mdnsresponder.log");

    static void Log(string s)
    {
        try { File.AppendAllText(LogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + s + "\r\n"); } catch { }
    }

    static void Main(string[] args)
    {
        var names = new List<string>();
        foreach (string a in args)
        {
            string s = a.Trim().ToLowerInvariant().TrimEnd('.');
            if (s.Length == 0) continue;
            if (s.IndexOf('.') < 0) s += ".local";
            if (!names.Contains(s)) names.Add(s);
        }
        if (names.Count == 0) names.Add("imac-windows.local");
        string host = (Environment.MachineName + ".local").ToLowerInvariant();
        if (!names.Contains(host)) names.Add(host);
        Names = names.ToArray();

        bool created;
        using (Mutex mutex = new Mutex(true, "Local\\imac-windows-mdns-responder", out created))
        {
            if (!created) return;
            try { Run(); }
            catch (Exception ex) { Log("FATAL " + ex); }
        }
    }

    static bool SkipInterface(NetworkInterface ni)
    {
        if (ni.OperationalStatus != OperationalStatus.Up) return true;
        if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) return true;
        if (ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) return true;
        string d = (ni.Description ?? "") + " " + (ni.Name ?? "");
        if (d.IndexOf("tun", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        if (d.IndexOf("vpn", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        return false;
    }

    static List<IPAddress> GetLanAddresses()
    {
        var list = new List<IPAddress>();
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (SkipInterface(ni)) continue;
            var props = ni.GetIPProperties();
            if (props.GatewayAddresses.Count == 0) continue;
            foreach (var ua in props.UnicastAddresses)
                if (ua.Address.AddressFamily == AddressFamily.InterNetwork) list.Add(ua.Address);
        }
        if (list.Count == 0)
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (SkipInterface(ni)) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                    if (ua.Address.AddressFamily == AddressFamily.InterNetwork) list.Add(ua.Address);
            }
        }
        return list;
    }

    static bool SameSubnet(IPAddress a, IPAddress mask, IPAddress b)
    {
        if (mask == null) return false;
        byte[] ab = a.GetAddressBytes(), mb = mask.GetAddressBytes(), bb = b.GetAddressBytes();
        if (ab.Length != 4 || mb.Length != 4 || bb.Length != 4) return false;
        for (int i = 0; i < 4; i++) if ((ab[i] & mb[i]) != (bb[i] & mb[i])) return false;
        return true;
    }

    static IPAddress PickAddress(IPAddress from)
    {
        var lans = GetLanAddresses();
        if (lans.Count == 0) return null;
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (SkipInterface(ni)) continue;
            var props = ni.GetIPProperties();
            if (props.GatewayAddresses.Count == 0) continue;
            foreach (var ua in props.UnicastAddresses)
            {
                if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                if (SameSubnet(ua.Address, ua.IPv4Mask, from)) return ua.Address;
            }
        }
        return lans[0];
    }

    static void WriteName(MemoryStream ms, string name)
    {
        foreach (string part in name.Split('.'))
        {
            byte[] b = Encoding.ASCII.GetBytes(part);
            ms.WriteByte((byte)b.Length);
            ms.Write(b, 0, b.Length);
        }
        ms.WriteByte(0);
    }

    static bool ReadName(byte[] buf, int len, int off, out string name, out int nextOff)
    {
        var sb = new StringBuilder();
        nextOff = off;
        bool jumped = false;
        int hops = 0;
        while (true)
        {
            if (off >= len || hops > 20) { name = null; return false; }
            int l = buf[off];
            if (l == 0) { if (!jumped) nextOff = off + 1; break; }
            if ((l & 0xC0) == 0xC0)
            {
                if (off + 1 >= len) { name = null; return false; }
                int ptr = ((l & 0x3F) << 8) | buf[off + 1];
                if (!jumped) { nextOff = off + 2; jumped = true; }
                off = ptr; hops++;
                continue;
            }
            if (off + 1 + l > len) { name = null; return false; }
            if (sb.Length > 0) sb.Append('.');
            sb.Append(Encoding.ASCII.GetString(buf, off + 1, l));
            off += 1 + l;
        }
        name = sb.ToString();
        return true;
    }

    static byte[] BuildResponse(string qname, IPAddress ip, bool announce, int id)
    {
        var ms = new MemoryStream();
        ms.WriteByte((byte)(id >> 8)); ms.WriteByte((byte)(id & 0xff));
        ms.WriteByte(0x84); ms.WriteByte(0x00);            // QR=1, AA=1
        ms.WriteByte(0); ms.WriteByte(announce ? (byte)0 : (byte)1);
        ms.WriteByte(0); ms.WriteByte(1);
        ms.WriteByte(0); ms.WriteByte(0);
        ms.WriteByte(0); ms.WriteByte(0);
        if (!announce)
        {
            WriteName(ms, qname);
            ms.WriteByte(0); ms.WriteByte(1);              // QTYPE A
            ms.WriteByte(0); ms.WriteByte(1);              // QCLASS IN
        }
        if (announce) WriteName(ms, qname);
        else { ms.WriteByte(0xC0); ms.WriteByte(0x0C); }   // pointer to question name
        ms.WriteByte(0); ms.WriteByte(1);                  // TYPE A
        ms.WriteByte(0x80); ms.WriteByte(0x01);            // CLASS IN + cache-flush
        ms.WriteByte(0); ms.WriteByte(0); ms.WriteByte(0); ms.WriteByte(120); // TTL 120
        ms.WriteByte(0); ms.WriteByte(4);
        foreach (byte b in ip.GetAddressBytes()) ms.WriteByte(b);
        return ms.ToArray();
    }

    static void Handle(Socket sock, byte[] buf, int len, IPEndPoint from)
    {
        if (len < 12) return;
        int id = (buf[0] << 8) | buf[1];
        int flags = (buf[2] << 8) | buf[3];
        if ((flags & 0x8000) != 0) return; // a response, not a query
        int qd = (buf[4] << 8) | buf[5];
        int off = 12;
        for (int qi = 0; qi < qd && off < len; qi++)
        {
            string name; int newOff;
            if (!ReadName(buf, len, off, out name, out newOff)) return;
            off = newOff;
            if (off + 4 > len) return;
            int qtype = (buf[off] << 8) | buf[off + 1];
            int qclass = (buf[off + 2] << 8) | buf[off + 3];
            off += 4;
            bool qu = (qclass & 0x8000) != 0;
            int cls = qclass & 0x7fff;
            if (cls != 1) continue;
            if (qtype != 1 && qtype != 255) continue;
            string lname = name.ToLowerInvariant();
            if (Array.IndexOf(Names, lname) < 0) continue;
            IPAddress answer = PickAddress(from.Address);
            if (answer == null) { Log("no local address for " + from); continue; }
            byte[] resp = BuildResponse(lname, answer, false, id);
            bool unicast = qu || from.Port != 5353;
            try
            {
                if (unicast)
                {
                    sock.SendTo(resp, from);
                    Log("answer " + lname + " -> " + answer + " (unicast to " + from + ")");
                }
                else
                {
                    sock.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, answer.GetAddressBytes());
                    sock.SendTo(resp, new IPEndPoint(IPAddress.Parse("224.0.0.251"), 5353));
                    Log("answer " + lname + " -> " + answer + " (multicast, query from " + from + ")");
                }
            }
            catch (Exception ex) { Log("send error " + ex.Message); }
        }
    }

    static void Run()
    {
        Socket sock = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        sock.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
        sock.Bind(new IPEndPoint(IPAddress.Any, 5353));
        var lans = GetLanAddresses();
        foreach (var ip in lans)
        {
            try { sock.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.AddMembership, new MulticastOption(IPAddress.Parse("224.0.0.251"), ip)); }
            catch (Exception ex) { Log("join " + ip + " failed: " + ex.Message); }
        }
        var lanStr = new List<string>();
        foreach (var ip in lans) lanStr.Add(ip.ToString());
        Log("started bound udp:5353 names=" + string.Join(",", Names) + " lan=" + string.Join(",", lanStr.ToArray()));
        if (lans.Count > 0)
        {
            for (int i = 0; i < 3; i++)
            {
                try { sock.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, lans[0].GetAddressBytes()); } catch { }
                foreach (string nm in Names)
                {
                    try { sock.SendTo(BuildResponse(nm, lans[0], true, 0), new IPEndPoint(IPAddress.Parse("224.0.0.251"), 5353)); }
                    catch (Exception ex) { Log("announce error " + ex.Message); }
                }
                Thread.Sleep(400);
            }
        }
        byte[] buf = new byte[4096];
        while (true)
        {
            EndPoint ep = new IPEndPoint(IPAddress.Any, 0);
            int n;
            try { n = sock.ReceiveFrom(buf, ref ep); }
            catch (Exception ex) { Log("recv error " + ex.Message); continue; }
            try { Handle(sock, buf, n, (IPEndPoint)ep); }
            catch (Exception ex) { Log("handle error " + ex.Message); }
        }
    }
}
