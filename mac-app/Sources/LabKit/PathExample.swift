import Foundation

extension AttackMap {
    /// An invented app, for trying the page without a report of your own. It matches the simulated box.
    public static var example: AttackMap {
        var m = try! read(Data(exampleReport.utf8), fileName: "example-attack-paths.md")
        let page = triage(Data(examplePage.utf8))!
        m.add(triage: page.rows, file: File(name: "example-triage.html", data: Data(examplePage.utf8)))
        return m
    }
    static let exampleReport = """
    # Example Shop attack paths

    Package `com.example.shop`, version 1.0. An invented app.

    ## Attack graph

    ### All chains

    ```mermaid
    flowchart LR
      subgraph ATT[Attacker positions]
        E1(["On-path attacker"]):::entry
        E2(["On-path attacker with a trusted certificate"]):::entry
        E3(["Malicious app or web link"]):::entry
      end
      subgraph Z0[Network]
        I1["#1 Ad SDK code update"]:::stage
        I2["#2 Name service over HTTP"]:::stage
        I3["#3 No pinning on the shop's hosts"]:::stage
        I4["#4 Cleartext push socket"]:::stage
      end
      subgraph Z1[App process]
        I5["#5 WebView native bridges"]:::stage
        I6["#6 shop:// dispatcher"]:::stage
      end
      subgraph OBJ[Objectives]
        O1(["Attacker's code running in the app"]):::goal
        O2(["Control of pages and settings"]):::goal
        O3(["Messages and pages chosen by an outsider"]):::goal
      end
      E2 -->|entry| I1
      I1 -->|escalation| O1
      E2 -->|entry| I2
      E2 -->|entry| I3
      I2 -->|prerequisite| I3
      I3 -->|escalation| O2
      I3 -->|prerequisite| I5
      I5 -->|escalation| O2
      E1 -->|entry| I4
      E3 -->|entry| I6
      I4 -->|prerequisite| I6
      I6 -->|escalation| O3
    ```

    ## Chain ranking

    | Rank | Chain | Links | Entry | Impact | Feasibility | Status |
    |---|---|---|---|---|---|---|
    | 1 | C1 Ad SDK update to code in the app | #1 | Network with a trusted certificate | Critical | Network | Supported |
    | 2 | C2 Takeover of the shop's channel | #2, #3, #5 | Network with a trusted certificate | Critical | Network | Supported |
    | 3 | C3 Forged push or link to in-app pages | #4, #6 | Network, or another app | High | Network | Hypothetical |

    ## Chain details

    ### C1 Attacker's code running in the app (Supported)

    - **Initial vector.** The reply from the SDK's update service.
    - **Prerequisites.** A trusted certificate; the app started with network access.
    - **Final impact.** Code of the attacker's choosing runs with the app's permissions.

    ### C2 Control of pages and settings (Supported)

    - **Prerequisites.** An on-path position when the app starts.
    - **Final impact.** What the app shows can be changed.

    ### C3 Messages and pages chosen by an outsider (Hypothetical)

    - **Prerequisites.** An on-path position while the push connection is open, or a link.
    - **Final impact.** Forged messages shown under the app's name.

    ## Relationship matrix

    | Issue | Gives attacker | Enables | Enabled by | Relationship |
    |---|---|---|---|---|
    | #1 | Code of the attacker's choosing in the app | C1 (E) | none | escalation |
    | #2 | Choice of the addresses the app uses | #3 (P) | none | prerequisite |

    ## Validation plan (evidence only)

    | Chain | Transition | Condition to verify | Evidence source | Possible if | Control holds if | Status |
    |---|---|---|---|---|---|---|
    | C1 | Update reply to package download | The SDK downloads the package named in the reply | HAR 12, 14 | Reply fields drive the download | Source fixed in the SDK | Confirmed |
    | C1 | Package to code loading | The downloaded package is loaded at the next start | SDK loader classes | It loads | It is refused | Theoretical |
    | C2 | Name service to traffic position | The app connects to the addresses in the HTTP answer | HAR 3 | Addresses used as received | Answers signed | Confirmed |
    | C2 | Page script to native calls | Bridges accept calls from any page in the WebView | Bridge classes | No origin check | The bridge checks the page | Theoretical |
    | C3 | Link to a screen | A shop:// link is passed to the dispatcher unchanged | shop:// handler | Link passed as received | Links limited to shop content | Theoretical |
    """
    static let examplePage = """
    <h1>Example Shop <span class="mono">com.example.shop — 6 findings</span></h1><script>
    const F = [
     {"v": "cond", "rule": "MASWE-0028 pinning (third-party)", "loc": "Ad SDK", "what": "The SDK's update hosts were decrypted.", "verdict": "Conditional.", "evidence": "HAR 12 POST update.ads.example.net/check\\nHAR 14 GET cdn.ads.example.net/sdk/update.jar"},
     {"v": "review", "rule": "MASWE-0026 cleartext name lookup", "loc": "Network layer", "what": "Addresses of the API host arrive over plain HTTP.", "verdict": "Review.", "evidence": "HAR 3 GET http://dns.shop.example.com/get"},
     {"v": "review", "rule": "MASWE-0028 pinning (first-party)", "loc": "Network layer", "what": "The shop's own hosts were decrypted.", "verdict": "Review.", "evidence": "api.example.com, api.shop.example.com"},
     {"v": "review", "rule": "MASWE-0026 cleartext push channel", "loc": "Push SDK", "what": "The push connection is raw TCP in plain text.", "verdict": "Review.", "evidence": "push.shop.example.com:80"},
     {"v": "cond", "rule": "MASWE-0033 bridge", "loc": "com.example.shop.Page", "what": "Pages can reach native functions.", "verdict": "Conditional.", "evidence": "Page.java:20 addJavascriptInterface"},
     {"v": "cond", "rule": "MASWE-0029 deep link (shop:// dispatcher)", "loc": "com.example.shop.Links", "what": "Links choose the screen.", "verdict": "Conditional.", "evidence": "Links.java:8 \\"shop://page/\\" + name"}
    ];
    </script>
    """
}
