#if DEBUG && os(iOS)
import Foundation

/// Generated locally from a fixed synthetic sentence, not from a microphone, transcript,
/// Muse audio, network resource, or user file. G.711 mu-law 16 kHz mono, decoded to 48 kHz
/// PCM16 before the normal video call encoder. No audio session/synthesizer is opened.
enum DebugSyntheticInputFixture {
    static let sampleCount16k = 72_894
    static let expectedCode = "ORCHID TUNGSTEN 86"
    static func pcm48k() -> Data? {
        guard let encoded = Data(base64Encoded: fixture, options: .ignoreUnknownCharacters),
              encoded.count == sampleCount16k else { return nil }
        let decoded: [Int] = encoded.map { byte in
            let u = Int(~byte)
            let magnitude = (((u & 0x0f) << 3) + 0x84) << ((u & 0x70) >> 4)
            return (u & 0x80) == 0 ? magnitude - 0x84 : 0x84 - magnitude
        }
        var out = Data(capacity: decoded.count * 6)
        for i in decoded.indices {
            let a = decoded[i], b = decoded[min(i + 1, decoded.count - 1)]
            for j in 0..<3 {
                var sample = Int16(clamping: (a * (3 - j) + b * j) / 3).littleEndian
                withUnsafeBytes(of: &sample) { out.append(contentsOf: $0) }
            }
        }
        return out
    }

    // Source text: Synthetic context test, please repeat the reference code orchid
    // tungsten eighty six.
    // Generated with macOS say -v Samantha -r 205 -o test.aiff, then:
    // ffmpeg -i test.aiff -ar 16000 -ac 1 -f mulaw test.mulaw
    private static let fixture = """
    en7+fPx+evx7ePh+e/Z8ff13/Px39P1z+Px2+v7//Hn6fXb5+3x9+356fvx+fn78eXz9/n38efp6e/h9/X5+/Xx7/H37/375eP/9eXn6d/Z9cPN+bu14ffd9
    /Phu8P1493x6eP/3dnzze3v3cvh4fvVzdfB8d/j9dvZ7d/V1+fNwffRv9/t28/79e3178nJ88Gnqb/r7a+zuXeruZeRq8fhn5Xp3e/PsZPn4/W7wc/7zZ+j8
    X91t/O5g53Zl33xi3m5n3Vrg5Vfc+lfab2XgZ//dWOzfVdvzX992Xddca9ha3mt+dOxp7W/0dOdua+9s7nxy8vr0X9ZR2+hZ217p9mDjb/t85V/lZN9mct9V
    01j03lvfdXn+9W7peWHbbGHYWe18fX7qWNRsV8pK1mHs+lrXa2TrdOto599Pzlbq9V/cX9dNyEXJWWLQV3LUTNNlXdJeXc9W5exh7Otb2V/4/O5j3mDu82Lf
    XdxV2GD3fPr/bOBta9dLylBtzk3Ram3u7mTm8FrWXXToa/Bj107SUdlwX9lg7PJoeN1Y1lfcZfn151XQV95c3VXRTcpLz0/PUdxn4WPjVtFLzlrm/e5n5F3s
    4VXSVtdZ21zte3TpX33p81PITNlx8GHy7V7aX/TWScRL3W77cOpi5XFzb+5o6G/wbPB9a/TpXdNPyknMUNhf6fZe21TVV+L4XNRU7/Bg43xm217hXtVP0Vtl
    z03e6Wxlzk7Tc1XLR8pO1E7c5E3LVu3kWNZc3VLKSc5c+eVlbddT3WPpW9BM0HNa2VrkX89JwDy8QslO3/dkdN1T13pUx0DHVvnlYNxY3Fzu42ffXttW2VPW
    ZPzx/1vWVtxo/PFk4G70e/x8/mz1fHPgXO58/WncVtBV2H1a4G96dHLhb/5h21nnbttNzU3cYuZezUrLV+xu003OWG/cUNbtVctL2l3tauJs6WLqemndXtxf
    0kXFR9XnTchM3WbqXdlyZ9ZQ4t9O1HVg2lvu6mbie23gamfpXeJi11HSW+/qbGngbGzdUc9P3HZn9n7mXd1Wz0zPT89Y8eRc2mx84ljQTc9U3W1j62xm2FHO
    VdRd5mzyb+hc01DVTs5MzVrzfm3620rCQ8dGyEzj/m3fWNNQ1Vnw10/PT9JS007NT9Rg72LcV9lT1Fzg7l/q+1jMRcRM99lNz03JWObWSMNAy1f23lLXX2Xd
    WtFT0lnwaXznW81LzFTv+2Xo617WXfTvXdhT2V3mWdBHxk/SVNpW2FfWTMhCwELOevloz0rJRMhN2Gnz30/NSs5M0lfMQ74/xU/n52t8dG12c/lu3F7iYOZt
    d9tX2mdp10zLUN9x+G7pafBm313jbOlsZdxT2FzYZmPgdm/7a95Qxz67PcNW3ljPSsxMz1bZWNBHzE3OUNdf5GHZTtFW1F3kaelr9HBq41LNS85W7eBU01bS
    XN9f3FDaZGfbX/XTS8VG1u9PyEXHR8xc6GbcWd9sXen+U81W8c5IznBV1nhe11r+21ry3FLXeWLpaHXta/T5bWzcVtdd42nWTtNQ2mhi6uph6N1OyU7PXG5l
    zEPJVtxq+2fkSc5zTcpX5vdX0lpw1Frq/+pm5WHcWtJX317wWtpNyE/WamlfzUe/RdZ4WvvgWchab+ZjYOtd2V3n6VHST8xX6PL4VuBsauRzadJFxE/gZej5
    YNdOykvNVt5Y0UzOVdz5bmLdVMxLz1bjWdNc+OroWd1d31vd7uhT01ZW1lrl7Gnw/EnIX1W+Qcx0WNRbZc5R39dV2fBb3uZKx0XYWV/q5FDLZ2Xh6lTLRMRH
    6N5d3XBu2Fzq6mHu4E7SXG7XWm/dVs5N0mnt+1fTSstsYNJK0HRPz03d2Fdn5FrIRtTpVNZb7nr/1Wdc213hXdhW3UzJTujgetNV32DrYM9W+VLRR8ZBvUna
    WN1QxU3GRMhL0lXl4GPwz0PQ9F7p1kfDQODMNrdLaMpN59RFwllQ0lle2V/je/nk507JUM1b5190cdxU1vta1k/lft/TRuHqUNlSyVR7zV1FwVvpzUPETkK9
    RG7DS93gRsn3S75J+9JO5l765s9IxE582dlIwj7IU0/KVk7HR9ZecdZRT9FRWtVR611Rzk5bw0z96Eq/OtXUU17rzk/CvFPFRLzbQbTrRbs91GxatFVTvz7g
    51jIR9rqP2NnTNZkSVNQQ/E8Vz9Bc0U+Uk1EQk1JRV9ARkhS6klZ31S21t64zMC2x66/uLLFzKu9tb67w7+9u8jfvnnoUM1G7UpNRUlHTDY5Oy85NDU0LzEw
    LDEsMi8uLy4rMC8zMTAzMC8zSkrmzcXCu7KrqaOgoaKgnp6dnJ2enqCkpaeorK+0vMnLYVtXRz46NDIvLy8sKyonJygoJyYkIiIjJCMiIiAgISEiICEfHx8k
    LDQ/Vu/Ktaqkn5qXl5eVlJOSkJGSlZaZnJ2en6iutsLY41lCPjowKywsKysqJyYnJiUnKCUkJSQjJCQkJCQiIiIjIiIhISEiIB4fKTZO18e9rqWempaTkJCT
    lJGPj5GTl5qbnqWqrLDCYEU+PDw4LywtLSsrLS0sLSsoKCwrKSkpJyYnJyQlJyYjIyQlJSQjJSYjJCQgJD3Hw7ytqKKalJORjo6Rk5KQkJOYnJ+jqbG8w9hM
    OjMvMDU0LisuMC8vMzUzMi8tLS4uLSonKCkmJSgoJCUoJSMnKSUlKSkmKCsnICvTr66spaCakY+Qjo2OkpSTk5Waoquusr19SUc/MSstMDIxLy0vNTg3Ojo4
    ODUvLi8uKignJiYlJSUlJSUlJScoKCgqKyoqLS4oJS/HqKSnpJ6Wj46Ojo6Pk5WWlpmfrLm7u89MPz03MS4tMDc3Ly4yOjo4PD04NjcyLS8vKyYnJyUkJCQk
    JCUmJicqKikrLiwrMDIqJjW5pKOloZuVj46Oj4+PlZmXlpqltL6+xeJOQTk0MS8tMDs5Li01OTo8PDo8ODMyMS4tKyclJSUkIyMkJiQkJyopKCsuLSsvNi8q
    Kzm/o56jpJuUj46Ojo+Sl5qYmJ2ou9bRyuVFOjo3LiwwOTo1MC4yOj49PDw8ODAvMS8qKiciIyckICMoIyEnKicoLi0rLjUwMDcwKji1oJ+joJuVkI6Oj4+T
    mJyamZypwtTM025PRD06Mi0vPD83Ly4uNjo1Mzs6MC0vLS0sKSQjJCMhISIkISElJiQoLCknLTAsLTMvKS7srKWlop6ZlJCQj4+TmJqZmJykrbS5vMLKz+5K
    Pjw+Rko7MTM4NTM3OjYzMC0sLiwoJiYkIiEhISEhISEhIyUlJScpKCosLCwrKy5KuaysqaGcmZaTkZKVl5iYmJmeo6aorK+usLnH5mBfYFBBOTY2NDEyNTYw
    LS0tLSspKSckJCQiICIjISAiJCMiJCYlJCcpJiYrLSotRNHAt62oop2bmpqYl5mamZmam5ucnZ2dn6Omqq62v836TD87NTExMS4sLCwqKSgnJiQjIiMjIyMk
    JCQmJiYmJycmJicmJiYnJygsND1N5Ma6sKqlop+enZybmpmYl5aWlZWVlZaYmpyeoqessbvG3F1KQTs0MC0rKCUkISAfHh4eHh4eHx8gICEiIiIiIyMjIyMj
    IyMjJSktMDc/U97Dt6+qp6Sin56cm5qZl5aVlZWUlJWWmJqbnaCkqKyxusTS9lZGPTcxLisoJiQiIB8eHh4eHh4eHh8fHx8gICAgISEhISEiIyUnKi0xOEFW
    3MS5sKyppqOgnp2cm5mYl5eWlZWVlpeYmZqcnqGlqa2yub/K315LQDo0LywpJyUjISAfHx4eHh4eHh4fHx8fHyAgICEhIiIjJScpLC4zOkNV6Mu+t7Guq6il
    o6CfnpybmpqZmZiYmZmam5ydn6Cjpqmsr7S5v8nZcVJGPTgzLy0qKCclJCMiISAgICAfHx8fHyAgICEhIiMkJigqLC80OT9LXuTOwry2sa6sqqimpKKgn5+e
    np6enp6fn6CipKWnqautr7O3vMHJ1OpjUUhBPDk1MjAuLSwrKikpKCgoKCcoKCgoKCkpKiorLC0uLzI1ODxASFBg8dnNxsC9ure1srCvrq2srKurq6urq6us
    ra2ur7CytLa4ur2/w8nN1d/zaltSTEhEQT49Ozk4NzY1NDMzMjIyMjMzMzQ1NjY3ODk6PD0/QkZKTlVebfPi2dLNysfEwsC+vby8u7q6ubm5ubi5ubm5uru7
    vL2/wMPGyczP1dvj8HVmXVdSTktJRkRCQT8/Pj09PTw8PT09PT4+Pz9AQUJERUdJS01QVFleZ3T16N/a1tHOzMvJyMbFxMPCwsHAwMDAwMDAwcLDxMXHycrM
    ztHW29/o8XttZF5aV1NQTk1MSklJSEdGRkZGRkZGRkdHSElKSktMTU5PUVRXWl1iaXH+8Oni3drX1NLQzs3My8vKysnIyMjIyMjIyMnJysvMzc/R09ba3eHn
    7fZ8cGplYF1bWVdVVFJRT09OTk1NTU1NTU1NTk5OT09QUVNUVVdZW11gZWpvd/zx6+bh3tza2NbU09LR0M/Pz87Ozs7Oz8/P0NDR09TW2Nrc3uHl6e3z/Hlx
    bGllYl9eXFtaWVdWVVVUVFRUU1NUVFRVVlZXWFlaW1xdXmBjZ2tuc3v89e7r6OXi4N7d3Nva2dnY2NfX19fX19fX2NjY2drb3N3e4OLm6evu8vl+enRvbGpn
    ZWJgX19dXVxcW1taWlpaWlpbW1tbXF1dXl5eYGFhZmhrbXB1ev/48+7t6ujl4+Dg393e3Nvb29rZ2tnZ2drZ2tnb3Nze3uDk4ebp7O7z/Px6dHJwbWtoaWZk
    YmFhXmBfX19eXl9dZGFiYGJeX2hlb2Jra2Nza/z5evh1/vdw9v32+HZ1cG778/h4eXx982x85mp4fvP29vH+dHh2fGzw4Xj+fHzy83ve7v30bHrzce5safhw
    c+p3eG946mf8bvr4a/Ht8H1bYHrf8OP9/+T/9OFu8uFb7m3d419fafz0cl5Weepl31/pbl30VWzj2Ova3up8e+vyfN/sZWNf4XN4+u/1ZOlqXn1l4GJ3/Gvy
    4Gzq2engVWzkUd1dWd9w6l152etc8ltU4tjkdfDW2OTcZ3xg7GJ92+5sVlFV+Ozv6F95WVzk3eTYWnn+bul83+Dk8Gfx9fXt9V9peN1S8eTqW19lUWrbeVNn
    1fPy/Nzi49tq/dvZ+OBXfe9Q6Ff352LVae/ZY+5mfuFj4Oxw8HlXZWJWalpqXE1oW09fWWNyaFRXWm5ZUWtcV21SVlzWZFtrY9dYx8XawNLhyc7G1um90OLT
    18rOzNPn3cbtZeLOyeL9+1t3/l5eZV9QREVTUk1KQkZBPz8/QkVCPjw+Q0ZDR0VHR0hLSlBXZFpTXG7V0Mm+v727ure2sa+ztLKxtLKytba4u77AwMXLzdLt
    /XdiW05JSEU/Ojc3NjIuLCwtLCooKCgpKScnKSkoKCkqKywsKyorLTA7Tf7Ov7ewq6einpybnJycm5ucnJ2eoKWpqquusri+yMzM3mlkX09FPjw7OjUuKysq
    JiUlIiAhIB8eHyAfHx8fICEiISEjJCQjISAhJCo1S97Ct66poJuYlZOSkpOUlJSVlpicn6SorLG3ur7PXVNjZVlbWEtERUQ8ODw5LSopJyUkIiIhHx8gICAi
    JSQiJCcmJScpJyYoKSYmKSciISg63LqxrKaempaTkI6OkJSXl5eZnKGor7vI0trX1PBMQ1Di1NbW4WpYSkA/PTcuKSUiIiIgICEgHyEiJCcpKSkpKysqLC0q
    KiwrKSkrKygmJSc0y6+po5+cl5KPjo2Nj5SZnJ2eoq2/3VVAP01b/t1eRl3HwL28xN9gUUM6OTcsJSMgHh8hIB8iJCQlKi8uLjExLi4xLy0tLSwrLCwrLS4r
    KSkrPbShnZyZlpGOjY2NjpObo6ytrbheOTQyMDdP1MfJ0djFtbCwuMr0Tjs1NS8qJiAeHh8gIyUlJyssLTU9Ozk8OzIyNjIuMC8sLS8vLzI0My8tLj6znJeX
    lpKPjYyNjpKYpchTVE47LiknKDBD4barrbS1sKyrsLzfPzIuKygoJyEeHiAiJSotLS4zNzs/Skc8OTUzMjEvLzAtLTA1NjQ6PTUsLXill5OTlJKPjY2Qk5in
    7jc0NDMvKSYrOErIq6Okp6yyr6yvx1w8LCcmJiYnJSEgICQoKy0wMTAzNjg+SD02NjIuLjAuLS4tLS8zNTg9OTAsPq6akpKUk4+OjY6Rl6C7Oi0zOzQsKy00
    SMSupaChq7Szr7PBZDwsJSMjJCcoJSEiJScsMDIzMTE0NjlCPzYzMC4tLi4vLi0uMjM1Oz47MixLppeSkZOUkI6OkZWaqVMsKi0xNTAtL0HOt6idnKCpr7S0
    uc9ELichHh8kJygnJCUqLTI6PDk1NjQ2OD48My4tLiosMDAsLzgxM0JJPDkyPq6YkZCTlJGQkZSYnaxJJyAiKjEvMDtN07SlnJqdpa+8wdVPNiggHRsbICgq
    KiwsLTQ+SUtIPzo0NDg6NjEuKyorLC4wMjU3ODxDSUU3ObydlJGSk5SSkZWZnKbTLSAeIisxMzZF2r2tnpmanqiyvMhmPS0lHhsbHSEnLC0rLTQ8RlhaTT82
    NDQzMzEtKScoKSosMDQ1NDlFRTs4RLqelZOUlJOSk5aZnajcKyAgJCsyOD1UzbmonJiboKi0xcxhNSolHhscHyUpLS8uLzhESlNbSDgzMjIxMC8sKCgpKSsv
    MjM0Nzw+PTg+vZ+XlJSUk5KTlpicpcQwIyElKy83PU7Tu6qemZqfp6+7y+s+LSUgHBseJSkrLi4vND9LT1hLOjMyMTAwLisoJycoKi4xMTI4Ojk3Om+sm5WV
    lZORkZOVl5uo8i4oKi4zNjhBY863pZybnqWstLrD9EEyKSEeHyMoKyspKSstMjg7OjYxLy8xNDMwLiwrKyssLy8uLjIwLC1cq52XlZWUkZCSk5KWoL1DNDhE
    Qzs8R01Wy66in6Ostbq8wddhQjQrJiUoLC0rJyYnJygqLS4tLCsrLjExMDEvLSwuLi4uMC8tLCow1qWbmZiWlJKRkpKSlqHCTlX0cExISUpFTdK0p6WsvMK9
    w8/i+kc4LykoLDItJycmJSMnKSkrKyopLDAwMTQ0Ly4xMS8wMzIvLSov5Kidm5mXlpSTkpKRlJ213MvHzO9QS0pFO0bBrq26ytHMzNfd4v1INi8uMTIuKicm
    JCMjJigoKCgpKy0vMDAxMjEwMTI0NDEtKy9UsqWhnpyZmJeWlJKSmaavray0vr/I21tGQGu7tsTs3NDefnLycFtFNzI0NzItLS0sKiorKywtLS0tLi4uLi8v
    LzE2Oj5DSldo6dLEvLaysbGxr66ura2trK2urq6tra6wsrW1tbe6u7zAxcvT63lrVkpFREA+PDo4NjY0MjIyMjAvLy8vLy8vLi8vMjU4Oz5ARkxWa93LxMPC
    vru3tbOysbCvsLCvrq6ur7CxsbK0tba4u73AxcnN1d7qeF5TTEhEQT89Ozk4NzY0MzIyMTAwLy8vMDEyNDU3OTs+Q0pRWmR35NTLxcC9u7q5uLa0srGwsbGx
    sbGxsbKztbe5ury9wMTJzdTe7nJjWlJMR0I/PTs6Ozo4NTQzMjExMTEwMTIzNTc4OTs9QEVKT1tq8eXZzsjCvry7uri3tbSzs7KxsbKysrK1t7i4ury8vsHI
    zNfm7nZeU05IRkxDPTs9OjU2ODcyMjMzMjAxMjMyMzIvLi45UEtESFNOXtzQysK/wcC6uLWzsrKurK2vsrGurbC3tbO0t7m7ubrF29ze3m1ZU09LQDw5Oz8/
    Ni4zNzgzLy8xLiovNjUuLjItLTE1Ly4vLC1A1r/Azsq+tLSwqqmqq6uqpaOkpqioq66vr6+yusTL3/na4VRKV085Njo3OT01LCwyMC0uMi4tLisqMDgtKi4v
    Kys1MCwuLCgpMkvMwsvDta6pop6enp2enp2cnZ6dn6esrLC5vM5RQkM5Li4xMC4tKiksNDQuLzY1LzA1NDM1MCstMy4pKy8sKSkpKCosKiUlKC491Lm1sKmk
    npqWlZWVlpiZmpqbnaSttsLcXUY5MzArJSYrLSwsLS40Ojw9SldMQj07PD45MS8vLCoqKSkqKScnKCgpKiooJyxJu66tqqSemZWUk5GSlpqcnZyeqsDQ+D4y
    LysnJiQfHiYtLCstMzpFXf3izs7/V2JpVUk+NTExLissLCknKSgmKS0qKCoqM8usrKyln5uWkpOTkpSZnZ2cnqm8ckU8NSwnJSQgHh8jKC0tKy46SVbt09bZ
    1uZiaOdfPjg5NC8wMCwpKysnKCwrKispJzi9rq6rpqGalJKUk5GVmpubnZ+ovlVKRTgtJyQjIR8fJCgqKyorNEdPUGB7dnVnWV1cSz45NDM1MS0sLSopKysp
    Ki0rJSpCv6+srKqfmJSTk5OTlZibnJyfq8BmUU48LSckIyIhICMoKigoKzM/R0ZJT1RgYE1LVEk5Nzk0MTIvKystLCoqLCwrKikqOcSurq+pn5mUk5SVlJSX
    mpucoKq3y+JpQC4pKCYkIiEiJSYlJysvMzc5PERLTlFLSldOPkFKPDc7Ny4xNC0rLSwqKyomK0fBubq3rKCYlpeYl5SUlpiZm5+jqbS7wP07MS4rJyQiISEg
    HyEjJCgrKy00Ozs/SUxPXmNcXV5VS0hGPzk4NzAtLy4qKCovRNnQ3cexpZ2cnZ2al5eYmJmbnJ6iqKquvd9bRzs1LyonJyYlJSUlJigpKy0uMDM3Ozs9QEI+
    QEdAOzw9NzQ1Mi4uLiooLDlFSUxNcLmpp6qpo5+bmp2fnZudnp+kqKeqsry/xtd4UkI7Ojs6NTEyMTE1Ni8tMTQyMjAtLjU2LiwtLS4wLikoKyssMDYzMzg7
    RtC+ytDAt66pqa2tqaWkpaiqqaepq66wsbGzub7AwcXL1OX8+ndbTUpHRURDPjs6ODc3NzUyMTAwMTEuLS4vMTMzMjQ5PkNISk1d59TOysXAvLm4t7e1s7Ky
    s7O0tLW1t7i5ury9vsHExsrO1drg8mpfW1VQTUhERERBPz07Ozw8Ojg3Nzc4ODc4OTo8PT5AR0tOVV915djSzsrFwcC/vr27u7u8vLu7u7y9vr6+wMPFx8nL
    zdLZ3OHufnBjW1hUT01MSUdGRUJAQD8+Pj49PD09PT4/Pj9CRklMTlBYY3Pw5d/Z0c3LycjHxcPCwsHBwcHAwcPDxMXGyMnLzc3P1Njb3+Xr+m9oYl5aVlNQ
    Tk1MS0lIR0VFRUVEQ0JDREZGR0dJTE9RVFldZnb17eTd2NTRz87My8rJycnJycnJycrLy8zNzs/R1NbZ297k6u74eG5oYl9dWldWVFFQT05NTUxMS0tLS0xM
    TExNTlBTVlhbXmRrc/7z6+Xg3drY1tTT0dDPz8/Pz8/P0NDR09TV19nb3d/i5urv+H53cG1oZGFfXl1bWVhXV1dWVVRUVFVVVFRVVldYWVpbXWBkZ2tvePvy
    7enl4d7d29rY19bV1dXV1dXW19jY2drc3d7h5Ofr7vL5fXZwbGpoZWNgX19eXVxcW1tbW1paWltbW1tbXF1eX2BiZWhrbnN6/PXv7Onl4t/e3dzb2tra2tra
    2trb3N3d3uDi5ejq7fD1/H14c29ta2hmZWNiYGBfX15eXl5eXl5eX19fX19gYmNlZmhqbG9zeHz8+PLu7Onn5ePh4N/e3t3e3t7e3t/f4OHj5Obo6+3v8vf7
    /3p2cW5tbGpoZ2ZlZWVkY2JjY2NjZGRlZWVlZWZnaGprbG1wc3d7fvz48/Du7Oro5+bl5OPj4+Lj4+Tk5efn6Onr6+3v8PP3+n17eHZzcG9ubWxrampqaGho
    aGdoaGhoaGloaWlpampsbW1vcnV5fP78+vXz8e7t7Ozq6ejo6Ojo6Onp6erq6uzs7e3t7/D0+Pr8fXt5d3ZzcXFwb29tbW1sa2xsa2tra2tqa2pqa2tra21t
    b3N3fHx+/v/7+fX18vLw7e3s6+zr6urs6+3w7u7u7e3r7O3u8PT3+v3/fHl0dnh7enl4dXR0c3NzcHBvb3BwcHBwcXN1dnZ2dnZ3eXh7fX39/Pv6+vn5+fr8
    /P3+/v78/f3+/318fX19e318fv7+fn17eXl5e3x9/35+fn59fn5+/v37+/r7/f3+/37+/v/9/f39/v5+fv///v7+//7+//3+/359fHt8e3t7fH18fn5+fX19
    fHx8fX7+/v79/f79/Pz9/v7+/v7//n7//v9+fn5+fn5+fn5+///+/v79/f39/v7+/35+fn5+fn1+fX18fH18fXx8fHx9fX5+fX5+fv////7+/v79/f39/fz9
    /f39/v/+fn5+fn5+fn5+fn5+fX19fHx9fX19fX5+fn5+fn5+///+/v7+/v7+/v7+/v79/v7+/v7///9+fn5+fn19fn19fX59fn5+fn7/fv///37//35+fn5+
    fn5+fn5+fn5+fn5+fn5+/////v7+/v7+/v///v/////+/v7+/v/+//9+fn5+fn5+fn5+fn5+fn59fn5+fn5+fn5+fn5+fn5+fn5+fn5+///////+/v7+/v7+
    /v7+/v7//v//fv//fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+////////fv/////+/v///v7+/v7+/v7+////fn5+fn5+fn5+fn5+fn5+fn5+
    fn5+fn5+/37//////35+fv//fv//fn5+fn59fn5+fn7/fn7//////v/+/v7+/f3+/v7//v7/fn5+fn1+fn59fX59fX5+fv5+fXt8fX7//f59e3d2d3l5fP37
    /v76fPzz+n73/XX+e2/99vr/9XpucnB29vvw5+bi5O726/Lv+3FrZW1zb3NzYGFlXl5ob/Lq6PB+bGt13tHP0uNrW1hi387P1vxUSEZGU/bf3etmSk1Y6M/E
    w8rR6GpVVvvg08rO51tNQElZ6dnMzt/zXU1GT2Dy2svT3/pfTk5TWufOys7U+lVNTlVy4dLb5WlYS1ZbX+rO0NHL2nZ+bWBv3uDb+2dVWmR2bGV3fOPd2f1X
    VFNMU3Hr1MXCytZoTj09Su7At7rL/z82OUfswbm6w+pLPDo9SO7MzdXeWkpLSmXMv8XE11VOXdvGubvAdkc/PD9U5tPK30M6MzI/0Lmwr7vnRT09TeHIv8Tb
    ZF1OXOx57dv0W3BZVGdjW+7S3M/P3t/c715VTE1PVWxVTk9MTF3118TAwL3E1/lnWlvX0drx905GSk5U4thnVUM7PldazLq6vcHOdHlZeubU0NtvTkE+PT9Q
    1MjBxdtcSUNGVtK+t7e+a0A7Nz/cwbu5xONOOS4zOE3Iur7A00xES0rVuLW8x21FPDlK98rBw+ZXTkhX5N3WyORQUE1JeeDk1dbiZV1Salt83t3Y72NoaVh2
    7VJf3efd08/MwdlnZUxMT0tIYFhj4f7839jPz3Lyak1OZ+TKv8bO42NgXlX87P5uaERBSkxX5eD37lxMa+bZwr3FycXbYl1PSlzb283K3WZJPDg9P1XVy8vw
    UEZMeMS3ub/tdlxTX8/wavBjT1Ng3c7z8GhCQExQ8c3Q0c/p0cznY+5sYlhPa2P16XlZfnhU6HtZ+U09UNZtzr/Oyb3M2NBrSFNcTl3+aN3XXFdTQkl35N7O
    z+JeSkdO6c7Lv77Pc1VHTHDPzM3lTUJFSU/u3dPJ13hd6Xlk82/1/d1iTUxR6ub+9NvHwcHBxuZDPjs+RvDh2MDJfWFLQd+9vr6+7EtHRVjVv7zB4kg8NTg9
    UNHGy2lKQjk8QElZbE5JWT4/TUQ7QV5PT09HQ0A/RuW5qqqywOFIRT4/0bexrrbP3dnNv764srC0xlzq2/O+r62ss8xOOjI+Rlu/v8jTRjxEPDg/RkhGMi0r
    KS04SlxhRDMuLCotNDU0QVtENi0wVLuurbPOUkY/ROCxqamttb69vrqsp6SiqK2yvLqxsK2pqau0vb3CzcC4wdXacEAwM0tHPEo+MSwnJyMkMDMrKCckIB8j
    JicsLSchICIjJDPtybu4wuNPU+bYxbCqqqiprKypop6dnJ2fpaipqaein6Chpay0vL28v7+/yu1LOjUyMzs4LiwqJiIfICIjIiMhHh4dHR4eICIfHR0dHR4m
    N1DSvbm7vr++w8W3raqpp6OhoZ+dnJuZmJqcnJyen52dnp+foamxsbO/y8bI5FpPRDgwLy8qJyYjISAfHh4eHh4cHBwcHB0dHR0dHRwbHB4lLTzUs6mmpqan
    rLGvq6ajoJ6dn5+dnJubmZeZnJydn6CfnqGoq6/FWEtJQT5HRTo2My4qKSkoJCQlIh8fHh0eHh4eHR4fHx8fICIkIyIhHx4kM/y0o5qWmJuepKurpqGenZub
    nqGgn56enZucnZ6en6Kkpamwv3hDNy4uMTQyMDAwKygnKCcmJiclJCMhHx4fHx4eICEhIiQmJycoKCYlIyAlO72lmpOQkZaaoautqKOgnpubnqKlpqalo6Cf
    np2eoKKkqbXLYT4uKioqKy8wLi0tLCckJikrKyoqLColIB8gHx4eISQjJistKyotLywoJyQmO7GemJKNjJGaoaiut7CnoJ2cnaOrsLO1ubKooZ+enp6krsVO
    MigiISMlKS4yMS4rKScmJioxOT0/PzkuJiAeHR0eIScrLzc6ODU0MzAtLCopNbqfmJGNi42WoKzAWk/Qr6SfnqCotdxGPELesqOcmZiaoLNYMCIcGx4kKzRJ
    XUc3LigkIyctOV3KytddOigfHRwbHSMtND1MWEY5MjEuKyssLDq3npiUj4yPmqi46zowQMCqoZ6eo63JPzAzScSrnZeWmJ2qdCseGhgaHyw+Yuv3TDUoIyMm
    KTNWzMjSaz4rIBwcHB0iLDlCUF5TPzUuLSwsKis4vqKblpCNj5mls945MD7GrKKdnKCrvVQyLDrJrKCZk5Oap786HxgYGx4mPdHL91tBLCEgJSkuQ8q9xdpR
    MyQdHBwcICk1RVllX0o5Ly0sLSsqMuGrnpiSj4+Vn7DPQi8uSbKjnp2coK9mODEzRbqjmpWTlp2wSSgcGBgcJTRPz8faQy8nISAjKzlZy7/FazssIx0bHB8k
    LDhNXE9GQTctKiwuKyg7sp+clo6Nkp2rukssKkC8qqCbm5+tzT8vLTzBp5yWkpSbqt4tHhkZHCMwUdDM3FE0JyIiJCcyVszHzNlMLyMfHh0dIiszOUJNRTgx
    LywrKywrOLqgmpWPjY+bqrpYLitBu6ifm5ufq8dAMDFJvqiclZOVm6fHMyEdHB4jLkZpZVdEMygiIycqMEnWz+hbQC4jHh4dHSAoLTM5Ozk1Ly0rLCwpKUWu
    npmSjY2Snau9Sy8y6q+knpydo7LeQDlDza6gmZWVmZ6s6y4kICAiKjlMTkpDNiokIiUoLTtZ399jPzAoIB0cHR8iKC41MzI0MSwqKywqJi7Fo5yWjoyPmKOw
    1Dw1UrWmoJ6eoazKS0FJ7rajm5eWl5ynwz8sIyAiKC86P0M/NislJCQlKjVIW2hkSTUqIx8dHR4gJSksLjEwLSsqKiknJSpLrZ6Yko2OlqCsvU44TLmpo6Ce
    oa3B+ktD+bOknZiVlpyltGguJCIkJigxQDswLy0lICMoLC88YfZLPTgsIh4eHh4eJCosKy8zLiorLi0pJytDtqKZk46OkpyptM5FTbyppKGfoKq84VlT27am
    nZiWlpmfrdY4LCYjJSsvMjY4MSomJiUlKjI8RlRYRjUsKCEdHR8fICYsLCosLiwnJy0sJCMwyqufl4+OkJeeqbvr/r+tpqGfoamxxXBd2LuqnpqXlpicpLN5
    OS0oJyktMDExLy0pJSUpKiw2Rk1JQz00KiQhIB4eICMmKCgrLCspKCkrKCIjMNGrnpaPjZCXnqe0zMiyqaWioaWtt8jx9cexp56ZlpeZnKKx8UI3KycrLy8t
    LjAsJyYpKysuOkREPzw5LykkIyEfHiAjIyImKCcnKSkoKCgkICdSr6OakI6Qlpmdp66rp6alo6assrm/xsG2raehnZubnJ6iq7jOVz0zLy4uLCoqKigmJyor
    LC81NDAvLysnJSQiHx8hICAhJCQjJigoJigqJiAhK023ppyVkpSXmZudn5+enqGnqq60trSxrquopKGgn5+fo6ars8P+Sj43MC4uLCgnKCgmJyssKywsLCon
    JSYlICAiIR8gIyMjJCYoKCcoKSglIyIpQb+soZuXmJqbmpqcm5qcn6SorK+vrKysqaamp6Wjo6Slp6u0wNBjRDw5NC4sKiknJSYoKCcpKignJyYlJCMjIyEh
    IiIiIyYnJycqKigpKigkJSw+3LiqoZ6enZybmpmam5yeoaWmpaWko6Ojo6Sko6Olp6mssrzK22JNSEA4NDEuKysqKSkoKCYlJSQjIiMiISIiIiIjIyQlJiYn
    KCgoKCcmJigsNET6x7qxrKmloZ+enZ2dnZ2cm5qZmZmZmZmbm5ydn6Knq661u7/GzdluTkY+ODQwLiwrKSYmJCMjIyIiIiIhISIhISIiIiIjIyMkJCQkJCMi
    JCcsMTlCWNzEuK+qpaKgn56dnZybmpiXl5eWlpaXmJmanJ6hpamts7m+yNX3WElAOzUwLSspJyUjIiEgIB8fHx8fICAgICAhISEiIyMkJSYnKCgoKCosLzY8
    RVfdxrqxrKilop+enZybm5qZmJiYl5eXmJmam5yeoaSorLC3vcbT+VZIPzk0LywqJyUjISAfHh4eHh4eHh4eHh4fHx8gISIjJCUnKCkqKywuMDU6P0lc4cq+
    trCsqqelo6Gfnp6dnJybm5qampqbm5ydnp+hpKeqrK+0ub7H0/BZSj85NC8tKigmJCIhICAfHx8fHx8fHx8gICEiIiMlJicoKSssLS8yNjs/R1Nw2srAu7ay
    r62rqaimpaOioaCfn56enp6fn5+goqOlp6mqrK+ytru/x9LqX01EPTk0MC4sKykoJyYmJSUlJSUlJSYmJycoKSorKywtLi8wMjQ2OTs+QkhOWm7m1s3Hwb67
    uLazsa+urayrq6qpqamoqampqqqrrK2ur7G0trm8v8XM1OB8X1RMR0I+PDo4NzU0MzIyMTExMTEyMjM0NDU2Njc4OTo7PD4/QEJERkhLTlJYX2v959zVzsvI
    xcK/vr28u7q5uLi3t7a2tra2t7e4ubm6vL2+wMPGys3S2N/sfGleWVNPTUpIRkRDQUA/Pj4+PT09PT0+Pj4/P0BBQ0RGR0hKS0xNT1BTVlpfZnD97eTd2NTQ
    zszKycfGxcTEw8PCwsLBwcHBwcLCw8PExsfIysvNz9PX29/m7vxyamJdWldTUU9OTEtKSUhISEdHRkZGR0dISElKSktMTU5PUFJUVVdYWlxfY2luePrv6eTf
    3NrY1tTS0M/Pzs7NzczMzMzLy8vLy8zMzM3Oz9DS1dfa3eDl6/L9dW1nYl5cWlhWVVNSUFBPTk5NTk5NTk5OTk9PUFBRUlNUVVZXWFhaWltdXV5fYm52evTt
    6eDb2dbT0c/OzMzMy8vLy8rLycrLycrLyszMzc3T1Mzd29vp/M3cWOt83lhNak9L3nA/7cJCQ1RpT1hhQ2L90D1Axm5PPkXFXllefUdaXkvO1EJOZ0zoz0Jf
    bEM43bxLRrpATK6iM02rU1G+s1RUxGLQZsXHPPNMyVrFxlbGObRQUrxvWD3GS2lM2rlDfr8399zuSVrDTdpGuVfatTTH3k/MWubURje0P+DIRzrcWmDRXNvs
    U1fM8cRzSM973MR0Y/zsPsnFXEn+90XUTM1y3spQU+nAwDndTlzEZj1XtF8+zNvRYLc2ObzAUjROx9w7zbg1v9w+acC8Wz86vF7LxltayUjL0VHQY0dP8/7Q
    RmvpRW/ZyjvF0kDJ0Uhbyu/HUWfFStC7O0jDQlDEV77UNtFhVHC9zDjnvklN2MF+bet7OmexPlrXRGnmT+HdSWy7NNDHcM9avWk8ye7hPcDQTFbl/TO4rj9M
    XuBcPstuQM7MNUq7rtA32clv0b02TsXOPjfDzso+VdhZ/MQ5RcbZXlPVxF7t50rMv+NK2VFZ78bXQVrfTNa4QEvr20pCud9L1UY8wMC7ODe4xzvPXzu/2NM9
    u8bqN0u9ZGZuVD65tzH5vu7ge3fG+UbOS3TKVj5CdsnvRNu8SVpucM1KxWA8zrZFVrrNxzpQ6lbEvTI1V+HSRrzDXj7yTtaucEQ1yrvdbe3mbb5ZSXnywz5E
    7+36P17nxelNPT7f0d9Id2JOSdzl5tM9RePnXVBHW1X7xV9Fd1V2vspJRz2wre+8zepcW06+trnrK1q0vbndb8rB3XHPt7xKPdG7uMtgYMTAeE1L+G4/PENz
    40AyPEhMPTQ4Qj8zLC9IPjQyLztCNTA2Q0g7NTxeV0Lft8DQ5NrAurC0xbWuuL63q6qtsbaurKiss7Cusru7tbW5vcDPfebfUUNLRDg1NS8sLzIsJiUnJSQl
    JiUiICEiJikmIiImJiYpMz05OUF7x729wbmurrGtpqSlpqajn56fn52dnqKjoaGhpKipqa2wr66xus3ue15HOzYxLCgoJiMiISAeHh4cHB0cGxsdHRsbHR4e
    Hx8eHyAhKDNBWHvQvbCppKKfnp6en5+fnp6enp2dnZ6enJqanaCjoqKkqq+zuL7FztnR2U43NTovKSkoJSMgHh8hIR4dHh0dHh0cHR4dHh4fICIjIyUjISEi
    JzRgvq+rqKKdm5mXlpicn6WopaCho6OioZ+cnJuam5+mqKmrrrfJdGxhTVJlTDswLS0rKCYmJSMfHyEjJCMgHh8gIB8gICAiJSUkKCsrKisqJiMiIivmqqKf
    nJmXlJKQkJSapLC7t6+rrKqmqKmhmpmanaSoqq+8xdd4RjMwOURIPjAtLy4rKSwtKicmJicqKicnJiMkJSUmKCkoKi4wLzQ4NC8sKy0oHxwlXqibl5WTkI+P
    jo+Rl6TMPzxK4svEv7uxq6Kcmp2hp7LDx8tPNy8sKSotMTM1NC8uMjk6OTk2MC8yLy4vLSknJygnKCssKy80NjY8Qzs1OjUtLCwnIR4iVKKXk5KSkI6NjpGV
    m65EKykvP1Bt1MOxqaKcmpyjrrvLbEc5LSgmJScrMDc4ODc2N0BCPzw4NTEuLjMvKiorKCUqLSssMjU1OUFCQkY9OTU0LisqKicjICRIpJeTk5ORj4+QlJmi
    tj4oJSw8VfDItaylnpqZm6CrveRVPzEqJCIjJCgvOTo6Ojs7PkZBPjo1MC8wLy8tLCopKistLjI1NzxDSFBYTkdGPTYzMy8rKy0rJyYsaqOUkJGTkY+QkZac
    qcU2Ix4jMERbyrWspJ2ZmJmfqrp6RjovJiEgICEnLjQ6PT48PURISj88OTUxMDMwLisrKyorLjEyNTtES01hcVxNRkA6NS8uLCooKSoqKSYq3p+TkJCSkY+P
    j5WcqsQ4JSAmMTtMecu3qp+bmZygqrW+yWc6LSciISMmKCstLS0xNjxKT0pFQT0+PDk3MSsoKSkoKSwvLzQ+TFBk5extVE1FPTYyLiwrKioqLCwrKS7HnpST
    lJWTkI6PlZ2ovE0yLjA4PURQaMSto52bnKCmqayuvHs5KyYkJCMkJSYmKC0yOkRWVU1LS0pEPjkxLCkoKCgoKi0vND1JVWnd2vBnYVJCPDkzLiwtLSwsLi8u
    LC1LrJuVlZeXk4+OkJefrL1sPzg3Ojw/R3HCrqOdnJ6hpaamq7fiPS0oJyYkIiMkJSYrMTg/SFBRS05VTkI7NC4rKikpKSkqLS80O0BHUVpUT1BJQTs4NS8t
    LCwrKyssLS0sKzHNpJuZmpqXkI6OkZiepKmwvtXreefl5si4rqmlpqipqKirsr7Nbkk+ODAtKysqKCgqLCwuLi8xMTIzMi4tLi0sKywsKywvMTEyNzo4OT08
    ODk5NzQyMTEvLi8uLS0uLSwtNWW5rayqpZ6Zl5eZm5qam56ho6Ojpaisrauoqq2usK+urrW+w8fHyNhRRUE9OjcyLSwsLSwsKiorLCwsLCsrLSwsLS0tLjAw
    MDM1Nzg3Njk7Ozs5NjU3OTo4MzAyNjg2MzM4RF3r39XAsquoqKmno6Cen6CioJ+foKOkpKSkpqqsrKytsLa8vby9xdXxZ15aUEY/PTw7OTc1MzMzMzMyMTEw
    MDIzMzQ0NDU3ODg5Ozs8PT0+Pz8/QENEREVEQkNFRkVDQUFES1RdZ3Px2sq/vLu6ubaysLCxsbCvrq6vsbKxsbGztbe3uLm7vb7AwsbKzdLb5fByY11VTktK
    R0RDQD4+Pj4+PTw7Ozw9PT08PD0+QEJBQEFER0hJSEdKTU5OTU1OT1JSUE9PUFJUWFxgZ2796NvV0M7MycXDwsHAv729vb29vby8vL2+v76+v8LExsfHyczR
    1tnc3uj+bWZgXVpVUU9OTU1MS0lJSUlJSklJSUlKSktLS0xNTU5OTk9QUlJTVFRVVlhYWFpaWlpbW11fY2dscHb77OTe3NrY1dHPzs3NzMvKycrKysnJycrK
    y8vMzM3Oz9HT1dja3d/i5+30/XhybWllYV5dXFtaWFdWVlZWVlVVVVVVVlZWVlZXWFlZWVpaW1xdXV1eXl5fYGFhYmJjZGdpa25wdXz58e3q5+Tg3t3c2tnY
    19bV1NPT09PT09PT09XW1tfY2dvd3uDj5unt8/p+eHJvbGlmZGJhYF9eXV1dXV1dXFxcXV1eXl5eX19gYGFiY2RlZWZmZ2dnaGhoaGlpaWlpaWtucHN1d3v8
    9fDu7Orn5OLg397d3Nvb2tnZ2dnZ2tra29vc3d7f4OLl5unr7e/1+v18eHRwbmxramloZ2ZlZWRkY2NjY2NjY2NkZGRkZWVmZmdnZ2hoaGlpaWpqamtrbGxs
    bW1ub3J0d3p9/fn28u/t6+nn5uTi4N/e3t3d3dzc3Nzc3d3d3d7e3+Dh4+Tm6Ors7vL2+f58eXdzb2xqampramhjX11eX2NoaGNgXVhaW19kaWBdVlVSWlti
    YWRbWVhZWVlaWWB28vxoXVFZXvDk3e31cu7b0tTffXfnxLewsrrWWEtT3cG9vsvjbGvy2Njyal1e4dDN1e5YUlZn3N7c23Pp3OxtZktJUufOx8fxUkpPU/jd
    WlVQbeHIxM9iR0BO8cXMaUY5OUPUyMjfUUdJ38W8wM9pb1hsy8rO1GlRTGJp2WXrSlZHRVNYW9jozsvO5tFtTtBmw8zoz0ZN3dvKvUtOQTHJVbu1zFJHM0VP
    W8xPUUTlPse9cNtmSmLLtcC/vUvqSWZf1OFUUUNYP8nf9s5H/Dns2tvPyVzJPs116XLOX1/ZVeHSScM9z09NaM3KQLItvT/YvnvU7UZfZtPM9mK8LsdfcdXU
    3Ws900ra8r9VXfpOWdhTuELM+z7AOr/wUcBOZ9VMV9T0YsbwQcw+2c9Nwk7VPr8/0cJN2dtDy07Q/uBNz0lofdDTS8paQMJBw2j26OI6uzzAU+HPQ8RM10rE
    StDlS8hZSsJGbM7lPbIyvUnXZ9BgbMY4vkrNcNdXZmxyeNnrSb48fcE4szrRzjy6PL1E1ORlXcs+wEPLVM9c21j66mhjy0vISdRSz0jCTdpW21h3acpEvz6+
    PNPhWtJg6l/85VTX813XTdNPykbPamPk50zKbkvBTk+7OshWzka9PcVcTr46uj3GT3zYVXDHObg+6ctF0ulNz13cY8pHz1x7//JUvTS1OshWV8NDxDu3M7hJ
    0FzOQMM/yV7k7eNK0GJPvDq2NbtMTr8+vlD0fl/aS8VN1mjzT8Y9vkrMP7c1vmVIvjm2OLpB9NNCxWVay1rXRL86u1dKvUpNvTe7R8pXZN5d6lrX40a/UlfC
    PL5MaMlEzVt4W85O1t9HvzzEU/HeVtNeW8k7tja3PLw4vkbOTbcvsDbSyTq3ROLWQME+uTq8QM9vQro3u07x10jJRcJCwVF8du5NwkjY3k3JRshJykbIT9VK
    ylbt62LLRc5U21TOWM9QbNBQ4s0+uTm+Rly/O7tC0Vz+Zed3/+ZpZs5FyWB6321QykXGRsJE1d9NzWJWxkDCRdbhUNJnVs9W7t5c5+NPzmV04FDGPbw6x9E8
    u0haxD7HbUzLeGFbxj65OLg5vUTp8d5MyFpfy0DN1j/CVV3GPb5BynBLv0PPYnLjTMROX8M9v0PMWu9ndcY6vEfu0FDw2mRQvzu9RNzQTt5f7dQ8sjCyOczt
    VM9Gvj3ARdF+UMtM0FbfWNZrauFl+GfYVOLdRbw7yHdMxEHET+LvWdpzeVPESnvJPb5FzlLbcl/bV9tua9pSz0fAPb49xm5Oylp9+FnJQMFGz+pEvUPg0kTC
    S9JO1v5Yyz63N79RdN9Z2mbpVM9lWdBU4W7fTcFC5cg+vD/Nd1nRR749xE91yT6+Sd/SPLg/4tJFvj/GVHvZT9RvbnHdV9lp8GDbae5Wz13tVspL3eZV0E/Z
    bGTWUM9YfdhV/dhdfHbaUNBeadJN0/BNx0nLTttvYs9HyVd64W5m5fZi6Wjsbutt9+tb3F3fbGneZPZ8buBe4HFq3lzdZ/brYON3auFj4W167WnqaORta99f
    7Hf2a+Fg6Hlm4V/gZf7pXtxf8PRw9nrzZuZ0b+pq6G567Hdu52z393h9+X57+/x6+nb9+nHvdnrxc/d09HX+/nx6/nv9evx6ePd5dO1s+fFv8nn9+/99+f12
    7nH+8m7wc/R4fPdz9np5+Hn+fX3/fX5+/Xx9+nx+/X7+/Xz7fP38e/l5+////Xr1dPl7fPt3+Xf9e/17fP13+319/n7/fv58+339/nv7fP75evd6+3r5en78
    efl6/f98/X19//16/X1+fv7/fv3+/f3+/vt8/P55+Hj9fHz+ev15+3n8fnv+fH57/n1+/n39/n37ff7///5+/Xz9/v///X79fP19fn5+fX5+fn3//37+fv7/
    fvx8/X7+/n7+/v39/v5+/Hz+/3v/fX3/e/99fX5+fn19fX19/35+/f7+/v3+/v5+/v1+/n7+//3+//5+/n3/fnx+fX19fn5+/n5+/n1+fX5+ff7/fv7+/v7+
    //7//v9+/v7//v7+/v7/fv9+fnx9fX1+fX5+/37/fn3/fH59fX59fn7/fv7///7+//5+fv9+/n7////+/v3+/v3//n5+fn5+fn3/fv//fv99/v//fX5+ff58
    enp8fn58/ff+d3JzdXl7e/zw+fHz+nh8+XP58/hzdvL77ezzfHR3ffDz8G1t83j8enR7/vhxfnJzeWhybnJ2/Pl6+/NxfOn2eGz9/vzr+PXw7/Pu9vn1dmxv
    fHhz9v51+fb9bXX7+X53fvzx9PLu8fx6fHJ7+3t1cXp7/nJu/Xl4dv94b3Z79vn08P34dXr5ff589/l++vt+e3z9/P38fv/+//99fn19e3t7ffx+/P7+/f39
    /f3+/vz8+/j4+/f7e3h4eXd4d3l4eHt6fXt8fXz/fn59fv7+/Pz7/Pv8fv39/P7+/f39/Pz8/f38//9+fX18fH19fHx8fX18fH18fHx9fX5+fv/+/f39/v7/
    /v7//v7+/f39/f39/v7+/n7/fn1+fn1+fn59fX18fHx9fX1+fn5+fn7/fn5+fn7//v7+/v79/v7+/v7+/v7//35+fv//fn5+fn5+fn19fX1+fX19fX5+fv//
    fv////7////+/v7+/v7+/v7//37/fn1+fn5+fn5+fn1+fn19fX5+fn5+fv////9+//9+fv/////+/v7+/v7+/v//fn5+fn5+fn5+fn5+fX5+fn5+fv9+////
    ///+//7//v7/////fv//fv////////9+fn5+fX5+fX5+fn5+fn5+fn5+fn5+///+/v7+//7+fv9+fn5+/v///v7+/v//fn5+fn7/fv/+////fn5+fn59fn5+
    fn7/fn59fn5+fn5+fv/////+/v7+/v7//v///v/+//5+fn5+//9+fn5+/35+fn19fn18fn1+fn5+fn5+fn5+fn5+fv78/v38/f7+/v3+fv59fX5+ff9+fn18
    /nx8fnl6fP79e/55/Pv6en1+enn49nb1fm/u7nT2fG36dPbteXrucu3oefNid+RscPTndnR8a+p4bm17eHf2cvf8d3vycHlvanBoc+Xp/mryfN7bZur601x+
    1GFm6dVWy1Dy2UHD0UxR2UJZy0vPW1vo515avDvcQGy2SsXqUcx8Pl+3X0x0QsxQuu07zcTuR8fNY9tWeUPIxEN7QMHJOOpVU9liWODUZNpUVrr3P+/lSc3I
    3Um/0zzGS8nVSttSS8ndaFvGPl7ROcvPamNfRtG7RtJVVr5pPb5lX8ZZQb3yTuJWdstFykBFv8VLd1zRZjq+zj/PwkhCuE/NUcFnPcg+wvc7tz5Lv7s9xsY2
    szC/wTu5NVRVw+zkXkzfPc/JSW79WT+/y19I2tFM3c3L0E/XyTi84lDRPtS/Oke2Ob9bVmdduslHNWKuPEzIR0XGXltLwbo5LbmxMLHQMEqyPErNvcc6zMBa
    0bzmNss/wDZLuG07Z81Od8dM4EbNzkZgbLZcTrxOc8flTkbNeFs9vUxUv0BIz1PATUHqZM/e7VTKwzzOv/zE8EVOwz62VTy67z9G0MjsQHHbN+W3PkunM0jn
    bbxYSVL1PrFgNLDZRttKt9M9vEY3tcY3VcdQzs5IxmlO6UxAxrs5QFVDrmzT2EPry0VdqznIUzPZda1RMbrsbEi6TlTF8EM8yrtCXeLKSs3KMt/N3s1S8U3V
    fGXc68o/yknKV8RrQf1cVu1t72ZX7j7svVHaylPlTb/bPLDDPkW4Vk3Masoww80vR7XjN8XXPmTcvtpKvn4xy7lA3MzeNTm5u2jQyz1awsxUO8b9N+JmfMBR
    PdXRybs/a0HIwktvR+dXxEZOvNFXQ8JrWsh9WFvO5DtDzbhMWcdPOMC6R7/vTUlSyMRYUc4zTeLFvUBZYXu8w/hGRte9R83ZN+xWPbew4FksStbOuH4qWtFJ
    S9S6zFnJWVK2xz88aG5ERmFYa8lVU8/pTFlWXullUEFI1O1ezdXgXGRRT87G5j03X8PDuMG8uNhRW7msukw3PNyxvvW/u2tJebywvGpAPXS9adrGyn1EW766
    50U4Ok9aR0BCQTUvPnj6UzYrLz9KPThBOC0sMU7L3UAwMVLZVF1QRTw7S23FwOY+zaemrsnIxrenqLG3sri+raKjq7S+uqqkq7e8ura5uLi6u8pnVmv6T0A7
    Ozg0LywrLS0qJyYjIiUnJiQhISIlKCgmJyYlKCssLSwqKSsvNlPY2d7YwbatqKepqaino5+enp+fnpybmpqcnZ2dnZ6hoaKlpqisrq2ut8DCzVtJQDg0Lisn
    JSYkIB8fHR0dHRwbGxwbHB0dHR4eHyEiISIlJSQjIiIkJy4967+5squlnpybmpqdn5+enZycnJydm5qamJeanJ+gn5+kqK2xs7m9vcDF6UI6OTQwLCcmJiMf
    HyIiHx8fHRwfHx0cHx8eHyIhIygmIiUrKCMkJyUiIB4hPrixraSfnZqWlZSSlZ6moZ+in5yeoJ2cnZqWl5ydn6Snpaiwtr3c3cfXfORXPDUxLi4tLCckJCMj
    JSMiJCEeHh8gHx8gICAkJSUqLCopKSssKCUnKCYhIB8fLr2popqZmZWRkZGQkpukqbCwpqOmpaOkopyampqboqqsrbG5yWJIRkI+Q01HOTAtLC0tLCooJiQk
    JCgoIyMkIB8gIiIjJSYlKS0uLS8zMC0sLSspKSYjJSckHx8uwKKal5WUkZCQkJGSmqjJTlnOvLa1sKuppp6Yl5qepa+4uslPPDcuKCkvNDU4Ni8tMDk5MzU1
    LSorLSsrKigkJCYnJyksLS8yMjg8PDo3MzEwLCoqKSgnJycpKSkkJEGomJKPj5COjY6QkpaevzgtLj/5xsC2raagnJiYm6OuwOFWPC8pKCQjKC0yNz46Njo+
    PT0+OTMvMC0tLi0qKiooKCstLC4yNDQ5Pj07Ozc0MC4tKyoqKSgrKystLi8tLCYwtpqRj4+Qjo2Nj5GWnq9ILS5C7sW3rqminZqYmJujssT9RDMtKCQkJysv
    PElMRkNGQEFAPTQxLysrLSwrLCsoKSsrKy4yMDE4PDk7Qj43NzgxLS4vKiotLiwtNTIxNDk1MC0rPayXkZGRkI+OjpCVmaC8OSwuPd2+t66jnpyYlZeco7Lv
    QjsuJSEiIyIoMTw9SlhCPUBHOzY3MCwqLCsrLSwrKisrLC4vMjM4Ozw9P0I8Ojk1MC4uLCsrKy0uMDA1ODg5Ojk2NC4pLcWbkZCQkI+OjY6SmJ2rUSwrNlbI
    uq6moJyZl5iborDQRTgvKCIhIyUpLjtISk5LRj5CPzkzMC4rKy0sKy0uKisuLi0vNDQ0OT08PkE+PDk3MjAvLi0sLS0uLzI2Njk5PTo5ODk1Liss6qCTkJGR
    kI6Oj5SZnqxXLSsxScq3r6eem5mXlpmfrMZQNy4qJCAgJigtN1JfT1lTTT9BQDgwLi8rKy0uLi0tLS4tMDM0NDc7PTxARj89PjkzNDEuLi8uLi8zNTU6Pj48
    PkA9Ojo5NTAsKkKmlI+Pj4+OjY6Rl52nzTAnLT7ova6oopyZl5eZnqvITDksKCMgICMnLTVBV11WSkdCPzk2Mi4sKywsLS4uLC0uLi4wMzc1OD4/PUJGPjw5
    OTYwMDAuLS8wLzU3OztBQj9DPz46PTk0NjUuKTe1mpCPj5GPjo+SmJ2nwzUoKTRtv6+qop2ZmJiYnKe9VDktKCQiICIoLTRDb+tsXU5HPz05MS8tLCotLS4v
    Li4uMDE0NTk7Oz1BREBAQTw3NjUxLy8wLy8xNjc5PEBAPkJEQDw/PTk5Ojg2ODUxKz2rlY+OjpCPj4+UmqCueisjJTfnt6yknpuZmJian63XPS4qJiQiIycs
    Mz5b6+RkVUVBPjk1MTAtLS4wLy8zLy4vMjA0OTo8PkRDSEdJQDw6NjMvLy4vLi80Nzk8QkVEREVHPz8/Pjw8PD09Pj4/QTwyNcSekY6Oj5CQkpWboazLNiIg
    Kk64qaCcmZiXl5icpblELCYkIR8hJiktOU/u0c7qUEI8OTYyLy8tLS4vMzI0NDQ0Nzk7P0NKSktRTkdFQTo2NTIwMDEzNTc8QEVIUE9NTEtIQD9APTs9QD5B
    SEpLTU9MTUs9NV6kk42MjY+SlpuirLl8MCEfKFWtn5qXl5ianJ6irt4yJR8fISQpLzU9TGXUxc30STkzLy4vLy8xMC80Nzk4OTg2NTk9PUVJTkxNT0xGQD04
    MzIxMTEzNjg7PUJHSUtNS0VEREA/QUJDREdNTE9TVl5YV2NcVFFWTj82TauXjYqLjZGYn6y6wuc4KCAmTqydl5SUl5ugpKmwyTspIiAjKCw0PUBDSlZ8blpF
    ODIvLzAxNDY0MzQ0NTUzNDExNDg8QkxRWE9NUEU/Pjo2NDExMjE0OTk8PkNHR0dJSUNDRURAQkNGREdMT1NVXWJiaGZuZmJcWFRPSj42SK6YjouLjZGZpLLE
    zvE8KyQra6qclpOUmJ2kqa2xxEEsJCIkKS85Q0dERUlTXFFCOTIuLi8xNDY2NTQyNDUzNDMyNTc8QEhNT05KSUM/PDk4NTM0MzU3Ojw/QENGSUhISEdFQUJC
    P0FGRkdMT1JVVmNfXGhrY2RkZGNcWlhTTEQ6PrydkY2MjZCYoK7Ay9FQMykrRLOgmJSUlpyiqayuueE4KyYlKS42QEZFQkNKUFRHPDQvLi0wMzY1NjQyMzQ0
    NDMyMjU4PENKTEtLSkVBQD07ODc3Njc5PD4/REhISkxMSkpJSURHSEVJSU1QTltjWmJuZGdkcG9mbH5uZGtvXVdYUEY7Oc+jlY6NjpCXnqu8wsZ0OiwsQrqj
    m5eWmJ2iqaustdA9LSknKS82PkJAPz5EU01EPTUwLi0wMjM1NTMxMjQzMTIyMTM2Oz9CSElKSEVFQT47Ojk3ODk6Oz1BREJKTUtMS0pIRERHRERIS0pNUFNX
    V1thXF1pZF9saGNkX2JgVltbU05QS0I5Osijlo+OjpKYn6u4u77qPi4uRbymnJmYmp2jqKmqsMdGMiwqKy83PD08OztBSEhAODMvLS4uMTMzMS8vLzEwMDEw
    MDI2OT1FSElJSklEREM+PDw7Ojs9P0FESExLTlBPUkxNT0pLTExNTE1UUFNcWltfYWFmaWpmaGtfX2BeXFZYVk9SUE1JRUQ9NjvJpZiRkJGUmJ2lqq20x0s3
    OVq5qaGdnJydnqCho6m36Eg+Ozg0NDU3Ojo6PEA/PDk1My4sLCssLS0sKioqKistLi8wLi80OUFBQEhAP0BBSUZBPzs8P0FHTFBNSlJlb2RZXnVrVUxLVGFd
    T0pQYFxQWmltd2BeW2J1XWf94XtTTUxob2RdTU9NS0tGQD89PuGyopuZl5iam56goaSqtsrv4MS0q6ahoKCfoKCio6WrtcTeZkxBPjw/Qj47Ojw9OTg3MzEu
    KystLCsqKysoJycpKy0rKSsuMzQ2Ojw/QD09P0JAPTs+QD4+PkFGSU5RVl9eUU5YW2FlXFZMTlBOV1leXlpfWVpiZF5paG/6X3dwXF5TW2dmaV1TVFZRTEVF
    RkE/UsSwp6GenZ2dnp+en6Oqr7i7urOtqaWkpKSjoqGio6WorLXCz+R2WVJVTUtGPTo6OTk4NjUvLSwrLC0sKyspKCcnKisrLCstLy8yNTs9Ojk4Ojw+Pz4+
    PDs6O0BGSkxMTUxGSE5VZWFZU0lKTU5WX1xVUU9PTlZvaWJdVVZaYltYaW5kWFNYWFpWUFZXVExISEVEP0Xova+rqKakoqGhoJ+gpKmsrq+urKqnpaSlpaOj
    pKSkpairr7a9w8rT2N/6XE5FQD48Pj06NjIvLi4uLi0uLSsqKisrKywtLS0uLzA0NTQ0Njc4ODk5ODk5Oj0+Pz8/Pz4+PkNGSEtIR0hGRUZITk1NTkxMTE1L
    TFRXU01OT1BUUVJQWGBaWk9QT0tLSUtMTkpJTFH51ca8t7Kvr62rq6qqqaqpqainpqSmpqSkpKWkpaSmp6mrqqyur7Kxtbq9wcTM0u/4bldPRUJAPTs4NjY0
    MjIwMDAuLi8vMC8wLy4wLi8wMTMyMjQyMzY0Njg4Ojc5Ozk8Oz49P0A/REBBQ0JIR0xLS0tNTlNPTk5SWVRNV1JeW1RRVWJTV1NUVlBTTk5vWlf3+9HP0cbH
    v7+8vri1trWxtK+usKytrqmtrKmtqqqtqqysrKytr62xr6+4srq4vMG+ws7E3OHaXetUUFhMQks6Szs/PDs7PDg6ODY9Mzw3ND4xOT8uTTE5QjM+PzZBRDNN
    Oz1JPz1WPUhMQVI+XEJhRFNQVEvmO9BEZWZVTtlE3FlYWdpF0k5f+21M10136kvb4VbZ327w3uO6RbZnw9zHy8q9zLrOwr+52q1vsMi8wry7vru9yLnJucy4
    0L3D6b3P2rtSvl/l01fUXuNbYldqQ91BXk9NTVFJS1BMRFdCX0BhQWo+bkdUTUtwQNdBcVdbSOBF30jfbkvpZ0rHRdn8T9RM4fRi4Whv3WBs2ljUYObfUNdd
    01jb9F7SXN5k2lTPYe5h22P+7mXZZ2XPUt7b8VbMQ74+vkvY51fTScdLxEjMTtlT3Xn09GXs7Vz0beDkWMdK3ftY1lrab+Fe21zh/Xf6d3J0embn/VvQTt9e
    3VTVX+xY00zSYvzw5lbLVOfr/33w81jTa2/XTspFyEnYXe7gS8A+xVTn9G9e01DcU8lJy03Sb1fQV99w8WXzZOBZ1V3ue3j1ef/810vKT95v7FDFP8BGyU/o
    0UK9Oro9w0fNVHLSTMxS8NtNz0zQXW7UT85NzEjJT9NYykXGTtxyY95k+t5l6l3aUdxm4lreWdZV3Xlsz0TAPcFIzFroXOhtaNle3VrdaGTZZOF4auNX22fy
    20zDPsVRfeJf+Ohp5FvNRMJGzVTWV9ZR11XSUNVV2VveZO1p6nXua+V2U8RBx1Tycvps7mXhYdpOwT69Q8xfY+Bd5Gn0827aWuziTstKzVTobute3WDp9Gjl
    WM9T22PybnXscO1s4GXrZORm32TcVNBMykvLTM9N1VTYWdhjY9ZQ2HZg0UvJRMJHy1rib/5Y1lTUbV7ORcM/vDu7O79J3u5w8HTyYNBIxknOWfDvV9luXctF
    wkDDRtFxZ95ce+Be323WRsREx0za61/gVvDeSsVIy0zPTc5a/NZO13xd11798WLoeHDsaOpq6mbkXNhX2VXZV977YdhPzkbDRMhQ12l4cG/ZU9psb+9g2VbZ
    YtZMzEzOV9lS0k/YZ/hq9d9PykbERslLzk3MSstO11jVYPRzevBh3mLdUMtK0mB53FbTT8tM0GHmXd1c7GvbS8ZHzl3wad1d/N1O2mX17v1s8txMy1Zw1VDQ
    WuvjWNlX4mDsd1rJQb9Cx1Lw2lDRUNVV01HKRMBDyE/ZZnDdTMdDyEvJQr07vEDMXu/vbPXsXOFg4GvnWc5GyEnDQ8dN1V5t7+tZ0l73fPpr3VbPSspO4e1b
    12H0budb3etOxUTGSMdJzlrm/mh+3kzFQcZIzVTWW+nqYH7jdXts/eFOxkLCSNzdTMlGxUrc5k/HQcBAwD/ARM5jbuBe3F7ZU9pd9O1x6+1d6W9g3l7e9Fvf
    ZtpLxUzj1kS/Psdb8ehf4XFf1Vbi71bLRslNzlXXUNFX5eBHvj3CSs5P2Gr/b+db1VXTVdRQ1WBt1lHRVN/rWtdSzEnJTNZ2WthsUsdFzf1NwDy7PclX3l/c
    ZP3fZO7mUc9OzEfJT+vaTspIzFbpdmnfWNVY495NyEvSWd/4Xd1g9uhl7vZq/ethdNxS1GJl007PU9JLxUjc6FXOUNp88lDFQ85gZNBNz1PMR873Sr8/yFn4
    8vtr31XPTM5P2G19cN5X2Vzsb+BQy0/p5GP952t8ed9MwUHLfkzBPb1C19pIxUbIU2rNQbw7wE5wz0XAQ8dJyk3RT85Q4OZQykjQYvv0bOde4ftd2Wls4V7l
    d27maPvmXedy+nR55FrZY+tr3VTPTs9P0lfdXtplZ9xoZ9hP0Ftt2FjcX+hg1E7VblzTUdBV2Vzm/WHWWezmW91k9udj5GXrdXPscfBw83PsXt5k7/xu9Wzh
    Wdlh8Pdn6mzvauVwa99a3GZu3VbPUdlsdu5k3l/q51nXXOJwd+podeFe5GLkavZ4/Pty6WXiYuRwcull42n3+XTtbexq6Wr1d3j0cfV1fnTucvx6/u9o5mbr
    cnjtc/h9//x67W3383D0fHXraO95fPVx83t383Dwbu91e/V1+Hx7+XX2efp6/Px6/v57/f15/nj+fXv+efp4/P169nX5/Xz8/H37fv7++nz+/Hv9fn59/Hr9
    /3v8fXx+fn3+fn5+/X36fX34ePp8ff/+fP77fPp7/f1+fn17ev53/n3+fvv/fn5+/3x7/31+ffx++v/6/Pt9fv58fv98/Hz8//1+/319fP98fn59/X39ff99
    fXz/fH7+fv1++/78fn79fX19fv17+v/6/v38e/59fX56fnj8fH3+fP1+fv57/Hv9ff59/f/+/v7//Xz+fX59/35+/v7+/H38//x+fn5+fX59fnz8fP7/ffx9
    fv5+/X3/fX59/319/33+fX5+fP19/35+/X39//z8//z+//59fn1+fv/+//7//X5+/359fn3/ff5+/n79fn59fn1+fX19fn3/fn7+fv7+fv59/35+/v/9fv79
    ff3//v59/v9+fn7+ff5+/v5+/35+fv5+fn59fnx+fX5+fv9+/n7+/v9+/359fX1+fn5+/v5+/f/9/n3+ff9+/v/+/v79/35+fn19fX19fn1+//7+//7+fv9+
    fn5+fv///v/+//5+fn5+fn1+fv9+//9+//9+fn19fn7//v79/f7+/v///n1+fn3/fv/+/v/+/35+fX1+fX7//v///n7+/35+fX19fn5+fn7//v7+/////35+
    fn1+fX5+fv/+/v7+/v7//35+fn7////+/v7+//9+fn5+fn5+fv////7+fn5+fn1+fn5+fv9+fv9+fv////9+fn5+/35+fn7//v7+/v7+/n7/fn5+fn7/////
    ///+//9+fn5+fn5+fn5+fv98e317ffv8//z8/vv5+v17dHP57vP6eHB19H548vJ3b/Pu63pwdHBpbXBw+Pt2dvBpXuzybP3o83T46+ry6vZx7er86ulocO/9
    dfvrdGhrbnJhaPXwZ2v0aGfz9nrp7uvrdHrm+23teG/293X4+O/oevv2/nf05WVw6W5W89hZbvJ1bGHn6fFod+ldZufgb3PfdWzo/PLob2d3bHnj7nv/cmru
    4nvv/G9yd2/z519v9XD/7en2bl7q717r4XBgZHntfvnd6V9u5PJs7d51YXLn4/tu8XVbYeX4Xu/6bmdy5ev1cez1bP3vfvvwfnZ6dHb46H7883lya3x+/np9
    7mtofvH58+f0evx5cHj19P5y935yeff0d3f2dmT68mtq6/J4+Pbs/XX692926Xpu8vR+fXt6+fd4+/p9/XZw+fFvfvVqdPL2e/3y9XZsePV9efl8cHX6/nH7
    7/JvdvZ2duz0d+/ufm508Oz7/fR3a3P/dnb5/XBtcfTxff7ueHT6+/77/ft6cP32d332/Hz89/p3e/b8c/30dnn6fXd5/vd+cf/+dXz6/Pj5fvr+effz+n59
    fX12evX9dnx+dHf5/Xx5fXx4evr5en76fn739fz+/Pr/e/z6fHl+fHt9/n15eH5+d3p+/X18/f37+fv8+/v6/Xt8/n7+/X39/Ht7fHv//np6fHt9/f/+/fz+
    /v///X1+fn3//f5+fX7+/v7+/v9+/35+fn7+fnx9/n59//7//37/fHx9fn19/n59fv39/f1+/n19/n59/v1+/v39/P5+/358fHx8fX5+fn7+/v5+//9+fXx+
    fn7//v7//v7//v7+/n7//v9+/n5+fn19fXx9fX19fn7//v7+/v7+/v7+/v7//35+fn5+fn5+//9+fn5+/////v9+fn5+fn5+fn5+fn5+fn59fn5+fn7+/v79
    /f3+/35+fX19fX5+fv///v7+/35+fX5+fv////7+/v7+/n59fX19fX19fv/+//7+/v7//35+fn5+fv/+/v7+/v7+fX19fH19fn5+//7+/v7+/v9+/35+fn5+
    /v7+/v7/fn5+fn5+fn1+fn5+fn5+/37//n7//35+fn5+fn7//////v/+/v7//35+fn7/fn5+fn5+fv9+fn5+fn5+fn5+//////7+/v//////fv9+fn5+fn5+
    /37/fn5+fn5+fn7/fv///////35+/35+fn5+fn5+//7///9+fn5+fn5+//9+///////+/n5+/35+fn5+fn5+fn5+//////9+fn5+fn5+///+/v7+//7/fn5+
    fX19fX7////+/v7///9+fn5+fn7/////////fn5+fn5+fv/////+/v///35+fn5+fn5+/37/fn5+fn5+fv///////35+fn5+fn7////+//7+//9+fn5+fn7/
    /37//35+/359fn5+fn5+/////v//fn5+fn5+///////+/////35+fn5+fn5+fv///////35+fn5+fn5+///+/v7+/v9+fn59fX1+fv///v7+/v////9+fn5+
    /////v7+/35+fn5+fn5+/////v////9+fn5+fn5+/////35+fn5+fn5+fv///v/+/////35+fn5+fn7////+//9+fn5+fn5+fn5+fv////////////9+fn5+
    fn5+//////////9+fn5+fn5+fn7////+//9+fn5+fn5+fv////9+fn5+fn5+fn5+////////////fv9+fn5+fn5+fn5+fn5+fn7/fn5+fn5+fv//fv//////
    //9+fn5+fn5+/////v7+//9+fn5+fn5+fn5+fv//fn5+fn5+fv9+///////+//9+fn5+fn5+/35+fn5+fn5+//////9+/////35+fn5+fn7//////v//////
    fn5+fn5+fn5+fn5+fv9+////fn5+fn5+fn7/////////fn5+fn5+fn5+/////35+fn5+fv9+fn5+/v7+/v/+/35+fn5+fn5+/v//////fn5+fn5+fn5+fv9+
    ////////fv9+/37///9+fv////9+//9+fv//fn5+/35+//7//v//fn5+fn1+fn5+fn7//n7//35+fn5+fn5+fv///////35+fn5+fn7/fv//////fn5+fn5+
    fn5+fn7/////fv////9+/37//37////+////fv9+fn7/fn5+fn5+fn5+fn5+fn7////+//////9+/35+fn7/fv9+fv//fn5+fn7////+/v7//35+fn5+fn5+
    fn7/fv//fn5+fn5+fn5+fn7/fv////9+fn5+fn7//////////////37/fn7/fn5+fn5+fv//fn5+fn5+fn7///9+fn5+fn5+//9+/37//37/fn5+fn5+fv//
    ///+/v////9+fn5+fn7/fv//fn7/fn7/fn7/fn5+fn5+fn5+fn7/fn5+////fv9+/35+/35+fn5+fv9+////////fn5+fv9+//9+fv//fn5+fn5+fn5+/37/
    /////35+/35+fn5+fn5+fn5+fn5+fn5+fv//fv9+//9+//9+/////////37/fn7/fn7//////35+fn5+fn5+fn7///7///9+fn5+fn5+fv///////35+fn5+
    fn5+fn5+//////9+fn5+fn5+fv////////////9+fn5+fn5+fv9+//9+/35+fn5+fv//fv///37/fn5+fn5+fn5+fn7/fv////9+fn5+fn5+fn7/////////
    /37/fn5+///////+/37/fn5+fn5+fn5+//////5+fn5+fn5+fn5+fv///v/////+/35+fn5+fn7//37//37/fn5+fn5+fn5+fn7/////fn5+fn5+fn5+fv//
    /////37/fn7/fv///////37//37//37//35+/35+fv9+fn5+fn5+fn5+fv9+fn5+fn5+/35+fn5+fn7//////////////37//37///9+fn5+fn5+fn5+fn7/
    fn5+fn7/fn5+fn5+/35+fn5+/37//////v/+/35+fn5+fn5+fn7/fv9+fn5+fn5+fn7//////////35+fn5+fn7//////////35+fn5+fn5+fn5+fn5+/35+
    fn5+fn5+////////////fv9+fn7/fv///35+fn5+fn5+/////35+fn5+fn5+fn5+fn7//37/fn5+fn5+////////fn5+fn5+fn5+fv////9+fn5+fn5+fn5+
    fv////9+//9+fn5+fn5+fn7/////////fn5+fn5+fn5+fn7/////////fn5+fn5+fn7/fv//////fn5+fn5+fn7/fv///////35+fn5+fv//////////fn5+
    fn5+fn5+//9+fn5+fn5+fn5+fn7/fv///////35+fn5+fv//////////fn5+fn5+fn5+/////////35+fn5+fn7//////////35+fn5+fn7/////////fn5+
    fn5+fn5+////////fn5+fn5+fn7/////////fn5+fn5+fv////////9+fn5+fn5+fn5+fv9+fn7/fn5+fn7/fn7//37//35+fn7/fn7///9+fn5+fn5+fn5+
    fn5+fn5+fn7//37//37/fv//fv//////fn5+fn5+fn5+fn7//////35+fn5+fn5+fn5+/////35+fn5+fv9+/////35+fn5+fn5+fn5+/35+fn5+fn5+fn7/
    ///+/////35+fn5+fn5+////////fn5+fn5+fn7/////fn5+fn5+fn5+fn7///9+fn5+fn5+fn5+fv//fv///35+fn5+//////////9+fn5+fn5+fn5+fn5+
    /35+fn5+fn5+fn5+fn5+fn5+fn7/////////fn5+fn5+fn7///////9+fn5+fn5+fv////////9+fn5+fn5+fn5+fv///////35+fn5+fn5+fv///////35+
    fn5+fn7/////////fn5+fn5+fn5+fv///////35+fn5+fn5+fn7//////37/fv9+fn5+/////////35+fn5+fn5+fn5+fn5+fv//fv9+/35+fn5+fn7/////
    ////fn5+fn5+fv////////9+fn5+fn5+fn5+////fn7/fn5+fn5+////////fn5+fn5+fn5+fv////9+fn5+fn5+fn5+/////35+fn5+fn5+fn7///////9+
    fn5+fn5+fn5+fv9+fn5+fn5+fn7/fn7/fn5+fn5+fn7/////////////fn5+fn5+fv///37/fn5+fn5+fn7/fv///////35+fn5+fn7/////////fn5+fn5+
    fn7///////9+fn5+fn5+fn5+fv//////////fn5+fn5+fn5+/////37/fn5+fn5+fn7//////37/fn5+fn5+fn7///////////9+fn5+fn5+fv//fv9+fn5+
    fn5+fn5+fn5+/37//35+fn5+fn7///////7/////fn5+fn5+fn5+////////fn5+fn5+fn5+/37///////9+fn5+fv////7+////fn5+fX19fn5+fv///v//
    fn5+fn5+fv///////v7+/35+fn5+fv///v39/f38/f5+/v77/Xx+/X3/fHx2evt9fHx6dGxweHj7/Pr49ff/+f/59vPu+Pl8/v19eHN3eW51d/z9ffTz/37v
    ef1+fPp3eXd8e/vw+fX8+HNiaGVwafr28PLg3e3t9+dxcG3u6ubg4+fqaX5qal78XFlebPFaYGZpcFptbWH07NjZ49v6/n7n1dTp7dnh52d4fF5bZnJuYXph
    XFR1fep86PBw6OT95tXu/ehlXmRZXVx27N/i2Nnr72Hbd+Zq/Op6Yn1faFVfcWVubtrpZWh0aVz13t/d083f5HlnTuBba/vna+J6Y+5ea/pcbuTu7PDk4Vhm
    43pXe+Z0anx8aGz51fz42VtPcP3d933Na+3nz2x6cGHq8+poflBfU11YbOLX093mY9b9W2bm8+Vh4Xbeae1gV1ZMZu9f6XPPWGTv2FjryNfb2uXo4v/qfWvb
    UWrn+05OTmJmaVzeWF530O/u4+TfZujZ4GPd9eJp8t7YeGJ3ZFNca/P6ddxgX2xga1z6X/nZctTY3vzu/Ghg1+vqaNDvd+NsfGFP6l3eXlludfRc6nN2Xl3Y
    b/t2597l7N7UUvPd4GN7dXZL+3BqY/7s8+jp2Pte5V3YbmPT921i7ltr4HLqZfhkVG/3W21h1uzdys5p6fbVTXvV+1taWO9TVOn7Wm7c8ORa3OXTeeN94GRa
    4WNg49pY3u3lUFNddFpgyeXu5uZU2WRYyfxc7/TWZ9rT32RjYWVtUE1vTmF2/drU6crX+9ZZXmRg5NrW/v1zYFplcWNZ6frwflJn9VX8+NHX3dHb92BZW+xc
    zmXi3uDfUHNpT+xac2Bt32F379xt4Px64GJ93OrL8PNX+070YOn23HL662t4611oXPR57u/t4+h6fHZU4VdXbE/iVvt5+edUembY5lfiZnVxW9hbfvppb7vD
    3sVr3k9Nem1l0crqy9/gbUjq637f0trUXN5hWd/4+Nnt5mZeYE9WSlVNS2VOUlhXTlBISE1CR0pIcFJVYVNRTktIU1lnzL/KvMjI1efNys29vsG9vcDFyMbH
    zcrFwsHHxc/d3vxv/XdjZV1PS0VDPjw9PTk6OTg0MjUyMjMzMzEzNDIyNDQ4P0dRaNrNy8W+u7m2sq+trKurqqmqq6urrK6urq+wtbe9xMzeelhNSkQ/PTo3
    NDIvLSwsKikoKCcnJyYlJSUlJCUmJiYnJycoKi0zPV/Jua+ppqShn52dm5qYmJiZmZudnqCkp6mssbm/zHdNRDw2NDIvLi8wLi0uLiwrLCopKSspJygpJyQk
    JCIgISIhISIjIiEjKC483bOnn5qXl5aUk5OSkZCRkpSYnJ6jqrO4vdJZSD01MS4sKywtLC0vMzQ1Njc2NDEvLi0tLCsqKSclIyEgICAgICEiIyQiISMrOXC3
    p56ZlpWVlJKQkJCPkJKXm56hqK+3vtRbQTUuLi0rKiwsKyssLjAzNzk6OTc0MC8vLy4tLCooJiQjIyIiIyIjIiMjIyIhJjfvu6qemZiXlpWTkI6Pj4+Rl5ye
    oKarsLvPWUE0Li4xLywsLi0sLTA0Nzs7ODk4MzExMC8uLSopKSYkJSUjIyUkIiMlJCQkIiQwZrmroZyZl5eVko+Ojo+Qk5ecnqCiqLHC4U08NTEvLy4sKSkr
    KyssMDIwMTQyMDI0Ly4wLiorKygmKSgkJScmIyUnJSQnJyAiM+u9raOfnZmXlZGOjY+QkZSXmZueoKWuw/xeTT0zMTAsKCgpKCgqKyorLi8tLjIwLi4wLiwt
    LSooKSonJicoJSQmJiQlJyQfIzXYt62oo56al5SQjY6Qk5OUlpeanqOouOf98E87MCklKCgmJSkpJSQnKy8zMi8vMTMxMzk4My8tLS0tLSspKSgmIyQnJSEf
    ICpZtLC4raGdmZSQjo6QlJWRkZWYnKKprr7X2vk7KyUkJCYjIB8fHyIkJiwwLSovOTk5Pz07Ozo4ODY3NC4rKywpKCcnJSIfJUW9ucK7rJ+YlZWTj5GUk5CQ
    lJibn6OnsMXYczwqIyQlIR4cHBwdHh8gJiYlKS8xMjs5OT9JPT1EQDk5Ny8vMCwoKighHypNxsv96LKempqal5STkpKRkZKXmZqbn6avur7PPCspKichHhsa
    Gx0dHB4fHyEmKSstLzI1PkA9P0RBPz44NTMyLSwqJSEt575qQv2tnpqcnpyVkZKSkpSVlpeZmp+prq200T4uKiwsIxwaGxwdHBsbHB4fIyQjJSouMDg4NjpF
    S0FDPDw2OzYtJitUu79APcGfm56kpJyTj5SXl5WVlJWZnqSmpaiyZzs1OzktIRscHyAeGxkaHR8gHx4eIigrKiosKzI5ODEvLzI2LikpULe/Pj67oJqeqama
    kZCVmZmWkpKWm56hoZ+kr9xKRlFNMyQeHyMkHxwaGx0gIB0cHiEjJyclJSktLS4tKSktLSQpW73yOk2znpugq6SWkJGXmZiUkZOWnJ6fnp+ns+ZOWtxKLSQg
    IyUmHxsbHSAgHh0dHh8kJiIhJCcqKikmJyYmJCpI0WYxQ6+dnqmro5aQkpmblpKQk5abnZycnaSyztbGy1cwJSMqKyUfHRweIyEdHR0fICQiIB8iKCcmJCUj
    IiImO+hSLjq0np6orqSWkJOZm5eSj5KYm5ycnJygs87OvstSMSUjKSwkHhwcHiEgHBwdHh8iJB8eJCcmJiUjIyEiLE5sOi9Pq56gra6ek5CVmpqVkJCUmJub
    m5udprTIwb3HSCwlJywqIR0cHR8fHhwbHB8gIB8fICElJyMhIyIgJThtRC43u6KgqbCmmJGSmZuXkY+Slpmampmbn6u8v7e68zgqJywuJh4cHR4gHxwaHB4e
    HyAeHSAkJCEiIiAfISxCTTcvUq2fpLCunZSSlpqalZCQlJiZmpmZnKSvt7e1vlUuKSwuKyIdHB4fHx0aGhweHx4eHh8hJCQhISIjHyMwUEoxOMqmoKewqJmT
    k5mal5KQkpWZmZmYmZ6nsrSztc0+LSovLSgfHR0fIB4cGhwdHh4eHh0eISQgHiEhHx4gKz5CMDF1qaGnr6mbk5OYmpeSkJGVmJmYmJmdpa2ysLTAQDAuMC4p
    Ih0eICAeHBsbHR8eHR0fHiEkIh8gIiIiHh8sQkAxNdWpoKetppmSk5eZlpKPkJWXmJeXmZ2lrLGvs8o/Ly8vLCcgHR0fHx0bGxscHh4dHR4fIiQjIiIkJCYh
    HyAvQz41NNeqoKitpZqUk5aYlpKPkZOXl5eYmJ2jra6xt81AMisvKiUfHRwcHhwbGRocHB0dHR0gIiQlJSUnKSopJyUnNllOOEHIq6SmqqaclZSWmJaTkJCT
    lZeXl5mboaqusLTKSzQuLSomHx0cHR0cGhoaGhwdHR0dICEkJSUlJyopLCkoJik0R088QfSvqKerqJ6ZlZeYl5SSkZKUlpeWmJmdpKqsrrjWRDYxLislHx0d
    HRwbGhoaGxwcHB0eHyIjJCUmKCkrLCwqKyovQFZJPmO/rKqpq6WcmZiZmJeVkpKTlZaXl5ianqOoqq2zyVM/OTYuKCMhHx4dHRwbGxscHBwcHR4fICEiJCYn
    KCkrKysqKzI+R0RFXMOwra2tpp+cmpuamZaVlZWVlpiXmZqcnqWnqa64yntKQTkvKyglIyIhHh4eHh4eHh4eICAhIiMkJSYmKCkpKScoKjQ4NzY9TtG9u7yz
    qqWin52em5mZmZeXmZmZmZqcnqGjpaqut8PU/lBAOjItKyooJSQiISEhICAgIiEhIyUkJicnKCkqKiorKyoqLzc0Njo9T9LJzLy2rqqmpKGfnp2dmpubm5yc
    nJ2foKSnqKywtcPR02BQPjw0My8tLCorJygnKSgnKCUoKiknKygoKyooKi0nKicpKjItMy80PU1XbNHHv7S3qaympaWgoZ+enp+enqCfo6GmqaWurrG0ur/H
    zNxRYktBQ0A5MTczLjEuLywvKyspLC4nKy0nKCopJi0oJiglLTUpMTQuRDxdSf3xwtO2urSwrK2qq6aopamkpqugqqmmraizq620t67FybPZystl005M0jd4
    Pjw+OT0zOzcsOS4vMS0rMiosMCksLS0lOic9JkQuPy9gN0ljTHr8zty/9bPGvbK0xq6wubWrt7C0s7G5rbusxLO1vsexx8u4erpfyNV663pM0znLOkpQOk08
    QzFoLUI/LFkvODM/Lzg5NUYudzFBST4/cjnZSG9YyUPE2dLQyNu3d7u+y7a/v7rFuri9vsCwX63evrjOvr/PzMXGR7I/vVLLSsZFYM453E5B/kBMQ3wvvym7
    LGlDN186Q0s7RENDRE5OPs4wvTTMTt1X5m/y8sdRtkG1Sr3L2r3MycfOzLzau9nBzMXZxsjS18Jy2cZaxlTHUNrgUdlExj/TPsY8bE7pPm1RWz3uR05G/zzQ
    MsY5Rcs4bUxgT9s5wEFbxz7KUefnYMtixlS2NK07t1K/bL1FtUW3S77PX8bk0dTk3spNw1bJXNNv6VjQTMVBx01a0D7BSk/FOcxLTuFSZv9H4Et3UV9ldj25
    L8VMV9hK/HfFN795Sd/FQsho3+db2drcWcJla9F83dlWztVLyV13wT/CauZ4Ub0+z9tQxjm6Rc1UZcZG4tdLz1HW20vOS/fIScVExVpZ/NdV8Mg+x0768thK
    zvU+vklx2d5c7VjcbubiVNV8TM9d1l3XWtRC1+Pwbm/QTs8+ydlH0vvXTV7JbEzT2lTdTWPuyz2/Q71OT748v0z+w0bpWslJ59tV3eBCvULhXchM7eBi42Lf
    b1jz0kzLS9z4Z888v+lMXs9QxEDF6US+PLpcPb/syTbAUfvpQ79MTMdL18U547xBxD3cvjzTXMNHYcNc5T7TxUlS68ldWOvP5UHVvl9GPbLmPlXD0kxEvldc
    O8C+SD16v+FEUrrPTXlayz1UtM5IRcf72UTd21XLWUPj0l5ixUDpUtC8N9nOTthZ8thdemDP3ktaxNBBTcViTtPJfDVbuL89P83B/z1U0v/au1pIO8O/YEBg
    u8hESUzHaO/AXT9Xvvc87r7FPkza4FDj18RHQWvU4EvZumdIRNXffWjgw1VGS8bP28n9TUHw6NxU6czVV05K+eTIyUpMRcfVRl7HyVND8ctlU8HZVGpZylZI
    0r9jP17A/05n3/Jlx/9FSc2+bkZUff5X5u7x1M9rVkv539Z0eWv523rR2E1W8mdga9Dee+fvTktZ3b9bQtPbW//Ox1BK7dxrUdvLzk5l+mRQ09pPUnvT6lv0
    Xl592tldbtTPdUti79Fr0e5STtTTXuLe5VZN+07e7+Fm+l5Yy1v04XbTbepXaGlP78fGYklVUGrrxsDcbWZJQ0zexMfq7uFgSUzp2tLVU1hH0MjoaWvWYVpc
    UEhOzNvU+u94aP7gVVDiz8/Y0eB2WHbgb1Zz29Rm2dfpVlVX8uP7/HXy3OxfWP7dfVNPWudzUEhJS05gUE1JTlBOUkdMS0xAP0tNVGd6W0xLWczV4vDV+NvO
    zM3LyMfMwsG8wL/C0c7PxcK/vL7FysjGzdrj2OPg3tPM3Oh7X1RJSEVITElGQUA+Ozo6OTo6OTg3ODk3ODk6ODg4ODk3Oj5NcmVv9/Dn4NDIxL25tbKxsLGz
    sq+urq2tra2trq+xsrO0t7i7vL7CyM/Z6/5jXFNNSEA9OTQyMS8uLi0tLCwsKyopKSkoKSoqKyorKysrKy0vMzc8RU5i4M7Evrm0sa6sqqelo6KhoKCfoKCh
    oqOkpqepq66wtLe8wMjR4XheUUlBPTo4NjUzMS8uLSwsLCsqKSkpKSkpKSkpKSoqKysrKysrKysrLC4zO0df3cq+uLKurKmmo6CenJuampqam5ucnp+go6Wp
    rLC2u8PP71tMRUA9OTc2NDExLy4uLi4uLy4uLi4tLS0tLCsrKysrKysrKysrKyoqKioqKSkoKS02RvjFurOtqqain56dm5mXlJOUlZWXmZqcnqKmq6+2wNJw
    SjszLywrKioqKioqKysrLC0uLzE1ODg4ODc1MzIxMC8vLi4tLSwsLCsrKysrKysqKCYlJis2VsS1rquppaCdm5mXlZORkJCSlJaYmZudoKWstL7TWEI5Mi0q
    KCYlJSYoKSkqKyssLS8zNjk8Pjw6OTc0MzIyLy4tLCopKSkpKSkqKikpKiopKSkmIyQpNFi+r6ysqqagnJiVkpGQkJCSlJaWl5eZnKCps77K3V1HOzErJyUk
    IyUnKSkpKSgpKy4yNjk7PDk4ODk4Nzg3NDAuLSwrKywsKysrKyoqKywsLCsrKSYkJSxAyrSur7Gto5uVk5GSkpKRkJGSk5OWmZ6jqrK2uspMNy8rJyYlJCIi
    JCUlJCYoKSwvNDMzNzo7Oz4+PDo7OTUxMjIvLi4uLCssLCsrKysrKisrKScmJCAiLU3Ct7e9va6dlJCQk5WVko6NjY+TlpmcnqClq7PFUjUtLS8sKCMfHiAl
    KCgmJigqLTE0NDY6Pj8/Pz8/Pj09Ojc1NTQxLzAwLy8wLy0uLy8uLi0rKSkoJB8jL1nIwcnax6mZkpKWmZiTjouMj5WXlpWWmp+psbvH/kI3MS0oIyAfISQl
    JCIiIygtLi4uLzQ7QEA+PT0/Pz07OTY0NTMwMDEwMDAwMDEwMTMwLi8vLCwsKCMhKDrfyeVYdregl5aanpyVjo2OkpaWk5CRmJ+npqasvO0+MTEyKiEeHiAh
    Hx4eHh8lKiclKS4vNj08NztDRkVFPz09PD09OTY4ODU1NzUyMzMzMjAvMC8sLCwqJSMqQ930TUn2sJ6Zm6KkmpCNjpOXlZGOjZKdop6bnqrBTTo8QTUmHRwe
    IB8dHBscHyQkIiQoLDI3Nzg9Q0ZNU0xHSlBMRkREQD4+PTs5Nzc4NTIzMzAvMC4tLCwqKCUlMuTVRDtjt6Scm6GnnpGNjpWXlJCNjZCanpuYmqS2z+lwUj0s
    IR8iIx8dHBwdHx8gICElKy4uMDY8P0dQUk1TbGpXVFVPS0lHQj07Ozo3NTQzMTAwLy4tLSwrKiooJSQsRe9JOUi/q6Gfoqeglo+RlpeUkY+PkpebmZeZoayy
    ucDOVzQoJicmIR4cGxweHh0dHiAlKSorLjQ5QEpKTVpkcOx3XF5mVk5OST8+Pjw4NjUzMS8wLy0sLS0rKisqKCYlKThMQTg+27SppqipopqUk5aXlJCPj5CT
    lpaUlZuhqKuuuNRJNCsqKyUeHR0cHB4dHB0gIyYoKi0yOT9JTU9j6uLe3uXq8XluXU1ISEI8Ojk1MTEwLi0rKyspKCkpJiUnJiIhJS05OjM3U8Wyq6uspZyY
    lpeXlZGQkJCSlZWUlpqeoaWqsL3dSDo2LyolIyIgHyAfHyAiIyQmKSwuMDY6PD9KUlFUYWxqa2xmXlhST0xHQkA+Ozg3NTIwMC4tLSwrKykpKSgnKCwzODg7
    R3vHubKuq6agnZybmpiYl5eXl5iZmZudnqCkqa2wt8DQ+FVFPDg1MC0tLCwrKiorKyssLS0tLzAyMjM2ODg5Ozw8PD0+Pz4+Pz8+PT09Ozs7Ojk3NjY1NDMz
    MjIzNDU3OT1CSE5c7dLHv7u2sq6sqqinpqSko6KioqKio6Slpqipq62vsrW5vsTL0+NyXFBLRkI/PTs6OTg3NzY2NjY2Njc3ODg5OTo7Ozw9PT4+P0BBQkND
    RERFRUVFRUVFRUREREVGR0hJS01PU1lfbfTh2NHNyMTAvry6uLe2tLOzsrGxsbGxsrOztLW3uLq7vb/CxcnN09rk+2tfWFFNS0hFQ0JAPz4+Pj09PT09PT4+
    Pz9AQkNERUdISUpLTE1OT1BRUlRUVVVVVVVVVVRUVVZXWFlbXV9kam968+jg3NjTz8zKyMbEwsC/vr69vby8vLy8vL29vr/AwsTGycvO0dbc4uv8b2ZfWlZS
    T05MS0pJSUhISEdHR0hISElJSktLTE1OTk9QUlNUVldZWltcXF1eXl5fX19fX19gYWJkZWZoa25yeP307ejj39zZ1tPRz87My8vKycjHx8fHx8fHyMjJysvM
    zc7Q09bZ3N/m7PZ7b2ljX1xaWFZUUlBPT05OTk5OTk5OT09PUFFSVFVWV1laW1xeX2BhYmRlZmdoaGlpaWlpaWlqa2xsbm9xdXl9/Pbw7enm4t/d29nY1tXT
    0tHQz8/Pzs7Ozs7Pz9DR09TW2Nrc3uHl6e71/XhwbGhlYmBeXVxbWlpZWVhYWFhYWFlZWVpaW1xcXV5eX2BiY2VmZ2lqa2tsbW5ubm9vb29wcHFyc3V2eHp8
    //z49fHv7evo5uTi4N/e3d3c29va2tra2tra29vc3N3e3+Di5Obp6+3w9fr/enVxbmxqaWdmZGNiYWBgYF9fX2BgYGFhYmNjZGVmZ2hpaWprbGxtbW5ub3Bw
    cHFxcnJyc3R0dXZ3eXp8ff78+vj18/Dv7ezr6ejn5uXk4+Li4eHh4eHh4eLi4+Tl5ujp6uzt7/H09/n8/n58enl4d3V1dXV1dXZ2dnZ3d3d3dnZ3d3d4d3d2
    dnV2dnR1dHV2d3h6ent9//79/v79/f38+/z7+vr6+fj4+fv7/Pz8/v5+fXx6enl5eHh3eHZ2dnh5eXl6eXz8+/n4+fj29fT09Pj59vX2+fv+/X17//55dXZ2
    dnV0enV2enZ4enp8e3t7fn7++/v8/Pj5/fv39fn49Pb08/L19/3+/v33fnhydHJ4em5xcm1vbXBtbXBxcX32/fju9+zs7/Dw+PDu7e748f/28vP0e3N0dG1v
    cnJ+dX3+e/3++HN79e36cXVn+ufj7XntenPr/GdoZ15nbfz9YGp1afvt7eh3bmVz7ODz8eR09vTs5fbjfmFq7un16uT7bnPe43Nod2pWXut6Xmdkb+Lb1nBU
    ZOfo3Nrg9tvp4O7g2F9PVFBSU15fcWlxaFb02918enN96dvkbePnbtvQ3vny/G1e6NBycGlmafXR5Wxp6etsZnvz+3VeY3tmdGNi4nhsV1v81eJcVE53fWZs
    d+rd+VVwx8XObWz76Vdl5vnR0fBWUdfK0F9k4FdOaeNseV1VXmz7ZVZs5F5ka2R22Nvjalxe/c7F1k9M587lXXzhaHJ49eF0/utiXtv+Tk5eyM1ZaGRT4s3P
    7mJ02m7Yxs5UTE5j3d5fTkth02xRe2xa+d7qd2z+3ll1zuhmXl5i/fjZ409lzutgV+DIz3hr9N7CyN9xW3ZgTGnPW0lGT9/WzO5BR9/m7PJrVk5t63jXzd5T
    VdHD2+/WVkjTyvJc+tZkUPDXXVjS9FZr7upjYtPqRk7O2XPob1ljftnaUE7cX3DO2U9N+sXIeE5HZ9TSclpZ6th1beDP3WBPbtfxYW1fd/xq9eDX6On04O5h
    7N3+a2r76PdaW1NdzupSQWTU+2Va7+poTlHav73wP0DTvMHxTl3i29tfbu1fTHra7mJHaM7n42hMbNnl733a1VlX59fvb2/rYFRjbdy/20ZO0N1bVk5Z39lQ
    TWTK1U5N5tPT1uxQecjhcX3l4Pra33n79mtrbFlbWWbjaF9hV27Wz9B4P0rG0GtTSmTk1O1QT9riS+/lcVhLXGDg0Gg+Q9PEy0s8XMvE9fbCyOtZ27y+bE51
    z77JTlrPyt9jZdnH0fZzZdrVc3zha2vu7WlVXWJRVfdUREdXa01EP0hURkFCUEtCOz9IR0o9PUFNXkA3ReLH7j1JvbnG9ei/tLnBvbuwtLm6tbCwtLy3sLK2
    vb+9ubrF2PHRzN1cSkZERUI8NzI0MjEvLSwtLSsqKioqKikoKSopKCcpKSosLi0tNDxFSEpgzLy7uLGsqaWjoqCenZycnJubnJycnZ6go6Wnqa21wMXM80k9
    Ny8tKykmJCAeICEfHB0dHh4dHR0eHR4eHx0dHh8eHB0hJSQjJSw3QD9F6buvrqqmn52bmpiWlJOUk5ORkpOWl5eYmZ6gpKassbzXYEk/NS8qJiQjIR8eHR0d
    Hh4dHR0eHx4eHyAgICEfICMkIB8iIB8jLCwoKTRGctfNw7apop6fnpqXlJSTk5KSkZGSlJeXmJicn6aqrLC+6E1BOTEuKCYiIiAfHx4eHB4eHx4dHiAhICAh
    ISIiIyMjIiMlJCEgHyQtMSwpM1fGv7/AsqKcnJ+cmJORkpSTkJCRkpOWmZmZnKGprbK8xXI+MzEvKiciIB8fIR4dHR8fHiAgIB8lJSIkJyYjJignJSYlJSYn
    Ih4gKzg3LSo9u6u2y7SgmJmbnJeRj4+RkZKQj5CUmJmcnZ6ircHGxnM/MiwpKCciIB0eHh4fHB8eICEjJSInJykpKiwoKystKiksKionKSglIR8uQ0UrKWCv
    p7m+rp2VmJqclZCOj5OSkY+Qk5Wam5yco6myzdrwWi8rKickIyIcHR4fHR0fHh8iJCQlJigpKyssLSstLS4rLCwrKiooJyciHypNSCooX62puMCunZaYmpyW
    kI6QlJKQkJGRlZubm52kqLPM0ulTLywqJyYjIhweHh4eHR8dICEkJCQoJysrKyssLSwuLisrLSsqKSkmJiIfKkZOKSdjrqu5u6+elZecnJWPj4+Sk5KPj5OW
    mpqdnqGqtsvK30M0LSomJyUfHh0eHh4eHR8gIiIkJyQpKiwrKi4sLiwuLSosLC0nJyomIR8sRD4sKE20qbfKsJ6WmZubl5GPj5SUkpCRlJaanJ2doayzx81+
    TzUrKigmISEeHB0fHhwdHx4fIyUiJCgqKSssLC0sLi0uKi0tKiknKiUiICc8QjElO7eqtc2zopmZm52Zk4+Qk5STkZGTl5mcnZ2hqLe/yulONTAnKCYkHx0e
    HR4dHh0dHyEiISYlJycsLCgsLS0qLy4qKy0rJykpJSIiJDVMNSYyuay1y7Wmm5ibnpuTkJGTlJOSkJGXmZubnqCksr/SyVM1MCknJCYgHR0dHh0eHR0fICEi
    JiQlKiwqKi4uKy0wLissLywpKSsoJCIkMkM8Ki3fra7EwKucmJuem5WRkJGUlJKQkZSXmpucnaOsuMvOZ0IxKicmJiEeHR0dHR4dHR0gICIkJiUoLCssLS8t
    LjMvLS4vLiwtKiopJSEpRUMtKEe4rbnItaOZmZyemJGQkJOTkpGQkpWYmpudn6eyv83TTDktKCYlJB8dHB4dHR4dHR4iIiQlJykqLi0uLjAyMDIwMi4vMC4r
    KiwoIiQ0RzcqLuOyr8TErZ2Zm52blpGPkZWTkJGSkpSanJuco6qvyNHcTDIrKiUmIh8cHR4dHR4eHR8iIiQmKCgrLS0sLzIvMDM0Ly8yMC4rLSsoJCY0Qzgp
    Mfa4uMDBs6CcnJ+dmJSSk5SUkpGSk5WYmpucn6auuMLLbD0zKysoJSAeHh0eHR0cHR4eISAjIiYpKSsrLi0xMTI0MjUxNDExLS4uKiYoPUIzKjjdv73NwLSi
    np+inpiVlJaVlZOTlJWXmZqanaCmqrC7wNBROjc0LikmJCIhIB8fHyAfICEiIiMlJicnKSoqKywtLC0tLi0sLCwrKCcqNDoyLTNR08jf3b+rpKeppZ6bmpub
    mpiXmJqbm5ucnqCipaisr7e8wtJlUEpAOjMyLy4sKysqKSgqKCgoKSkoKSorKiorKywsLSwsLS0uLCssMTc1MzQ9SmBiZOPGubi1sq2qqKenpKKhoqKhoaGi
    pKamp6mrrrCytLm+ydLa4WlNREJCPjo2NDQ0Mi8uLy4uLS0uLi4tLi4uLi4vLy8uLzAwMjM1Njo8PkFJVWD+5NXKwr28uraysK+urq2srKysrKysra6vsLGz
    tbe6vL7Dyc3S3PVnW1ROS0VAPz49Ozk4ODk4NzY3Nzc3NzY3ODg4ODg5OTs8PT0+QUVJTE5TX3js4djPysXCv727ubi3trW0s7O0tLS0tbW3uLq7vL7BxcjL
    z9fg7nhoXVVPTUtJRkVEQkFAQD8/Pz8/Pz8/Pz9AQEBAQEBBQUJDREVGSEtNT1FVXGl39efd1s/MysjEwb++vb28u7u7u7u7u7y9vr6/wsTGycvO09ne5fB6
    bGNdWVZST05NS0tKSUhISEdHR0dHR0dHR0dHSEhISEhJSktMTU5QVFdZXWNte/Lp39rV0s/MysnHxsTDwsLCwcLCwsPExcbIycvMztHU2Nvf5u74em5nYV5c
    WVdUU1JRT05OTk5NTU1NTU1NTU1NTU1NTU1NTU5PT1BSVFZZW15janB79+3m4NzZ1tTR0M7NzczMy8vLy8vLzMzNzc7P0NLV19nc3uHm6u/3/3dva2hlYV9d
    XFtaWVhXV1dWVlZVVVVVVVVVVVVVVlZWVlZXWFhZWltdXmBkZ2tweP317urm4t/d29nX1tXT0tHR0NDQ0NDR0dLT1NXX2Nrc3d/i5ent8ff+enNubGlnZWNh
    YF9fXl5eXV1dXV1dXV1eXl5eXl5fX19fX2BgYGBgYGBhYmJkZWZoamxvc3h++fPv6+jl4uDe3dva2dnY2NfX19fY2NnZ2tvc3d7g4uTn6uzu8vf8fXl2cm9t
    bGtpaGdmZWVkZGNjY2NjY2RkZGRlZWZmZ2doaGlpaWpqampqa2tsbW5vcXN2eXz/+/f08O7s6ujn5eTj4uHg4ODg39/g4ODh4uPk5ebn6ers7e/x8/b5/P98
    eXd1c3Fwb25tbW1sbGxra2trampqampqamtra2tra2tra2tra2xsbW5ub3FzdHZ4ent9//38+vj39vX09PTz9PP09PT19fb29/j5+/z+/359fHt7enp6enl6
    enp6ent7fH3//v79/Pz8/Pv7+/z8/Pz8/P3+/v7/fn19fHx8e3t8fHx8fH19fn7//v7+/fz8/Pz8/Pz8/f3+/v///35+fn19fH18fHx8fHx8fX5+fn1+fn5+
    fn5+fn5+//////////7///7+/v/+/v7//////37///7+/v7//v7+//7/fv9+fv7//35+fn5+fX19fn19fX1+fX5+fn5+fv9+/n7/fn7+//7+/vv8/P38/P/+
    /v5+fHh6fH57ff/+ev59fXt9e3v/evz8/P19/fv6+fp+en7//fz++v94e/309Xl2cfn18f34fnF57t/pb2Xw/mv79N7ue25TaFtddt/t4N3z6Wl3YlBhVPzr
    bOxib9XezNt53Wr+8VnxbdR6cdfZ8FRVXGZuWW7r1OFh3efg7mdXV2hlfvTd4vJwTmTz6GTkz2ve2ODe1+tWT/NZUOPsXOvdblVu/U9P/GpfX3zu2sbI8F5f
    99521d9V+Gza0OLMe1pVSl7r0d9vZWlZ/dnY1v9NV3By3m/a21BdTm/V2tTf1NtaRUt3V15MYF1n1lzYzt13SOjY3MPa3uH72ulr5nRrbWNeePra6fHyWFxW
    V1pcXE5IRUVRTE5JP0RAQUNHS0tERURGQ0RAQUZKSUhKSExEREtPUFNOS0f71srEu7e5t7GwrauqrK6sq62tra2wsbK4urq9xMrHztrb+GJTT0xDRUQ+PT05
    NDQ0Mi8wMC4sLCwqKywrKisrKyosLS0tLS4wMDAwLy8yMjAvMDAuLSwuOEdu0MC3sKyopJ+bmZiYmJiYmJiYmZmanqWoqa2xs7a+yMziTUp36VhOT0dCRT42
    Njo4MC0sLCopJyYkJCYkISIkJCQlJiYoKywrKy4wMTAvMDIyLi0tLCwqJyUmJCAgJi9OxLqvpJ6dmZWRjo2Njo+SkpGUmJmZn624vs55YVpOSUQ9OTs9QExQ
    SEdNRz06ODc0Ly4vLCkpKScmKCgoKCgpKSkrLS4vMzc3Njo9Ojk+Pjk4OTcyLi0uLCgoKSYkJCEfJkC8rKWem5iWk4+OjIuMjpKWmZqbnqKotuhHPDc3OTs9
    PDc0NDY8S2NrXVlVRTs8PTgzNjYuKioqKScpKywpKCstKyoxOjQ1Q0c8PUhJRUVFR0Q7Nzg2Ly0uLispKSkpJiIjLWyvoZyZmJeUkY+OjYyNj5WbnqOnqKmx
    1z81LiorLzI0NzQwMTExOlJhWGdeRj08OTY3NTAwLiooKSgoKisrLC0tLjE0Njs/QkZJS0xOTk5OTEpFPz06NzQzMC8uLSwrKyooJSUw87ChmZaWlZSSj46N
    jIyOk5ean6SmqrHAaD83LywtMDAwMzU0NDU6P0ZLVVdMRD87NzY0MzIwLy4tKysrKyssLS4vLzEzNjc6PT8/QENCPz8/PTw6OTc1MjAwLy0tLSwrKywqJycs
    PsKonZiVlZaVk5GPjo6OkJSXm5+lq7C7zfNVQjgzMC8vMDQ4OTk7Pj9BR0pIQz46NzUyMTEwLy8uLSwsLCwsLS4vMDEyNTY2ODo7Ojw9PDs8Ozo6ODY1NDEw
    MC8uLi4tLS0sKyooKTBJwamdmJWVlZWUk5GPj4+QkZOXm5+nr73M2fdWSkQ9NzQ2ODg5Ojw8PD9CQT89Ozc0MjAwMDAwMDAvLy8vLy8vMDEzNTc5Ojk7PDs6
    PDw6Ojo5ODc2NDQxLy4uLSwsLCoqKyopKCYmKTFLvKedmZaVlZWUlJOTkpOTlJWXmp2jq7fI8lJKSEdERERAPTs4NTM0NTk9QUZJR0E9Ojc1NDQ0Njc4ODg3
    NTMyMTEyNDY4Ojw9PT09PDs6Ojs6OTk4NjMyMC4tLCsqKikpKSgnJiYnKzVbvKuhnJmYl5aWlpaWlZSUlJSVl5qepa6802JOSERFSUdBPz04NDIyMjQ3Oz9C
    REVFQj49PDs5OTk5OTg3NjU0MzMzNDQ1Njc3ODg4Nzc2NzY2NjY1NTQzMjEwLy8vLi4uLS0tLCsqKy44Ts22q6Wgnpycm5ubmpqamZiYmJianJ6ip6yyusHK
    097sdmBUTEdBPjw6OTk5OTo6Ozw8PDs7Ojk4NzY0MzMyMTExMTIyMzQ0NTU1NjY2NTU1NTU1NjY2NjY2NTQzMjEwMC8vLy8vMDM3Pk3xybuyraqnpaOioaGg
    n56dnJubm5ucnZ+ipqqtsba6vcHFys7W3/xfUUpDPz08Ozo6Ojo5OTk5OTg4NzY1NDQzMzMyMjIzMzM0NDU1NTU1NTU1NTU1NTY2Nzc4ODg4Nzc3NjY2NTY2
    Nzk8Qkxf4MzBu7ayrqyrqainpqSjoqCgn5+foKGio6Wnqautr7G0t7q9wcbL0tzvaFhOSUQ/PTw6OTg4NzY2NTU0MzIyMTAwMDAwMTEyMzQ1NTU1NTU1NTY2
    Nzg5Ojo7Ozs7Ozo5OTg4ODg4ODg5OjxASFRy2svBvLi0sK6tq6qop6ako6KhoKCgoKCio6Wnqautr7G1uLu+wcbLz9nmdl1SS0VAPjw7OTg4NzY1NTQzMzIx
    MDAwMDAwMDExMjIzMzQ0NDQ1NTY2Nzg5OTk6Ojo7Ozs6Ojo6OTk5ODg5Oz5ETmXdy8C7t7Owrq2sq6mop6ako6KhoaChoaKkpaeqrK6wsrW3ubu9v8PIztrx
    YlRMRkE+PTs6OTk4NzY0MzEwMC8vLy4uLi4vLzAxMjMzNDQ0NDQ0NDQ0NDQ0NTU1NTU1NDMyMTAvLi4uLzI3P1DjxrqyraqopqWlpaSko6Ggn56dnZ2enqCi
    pqmsr7S4u76/wMHDxcnP3PdgUktGQj8+Pj49PDw7OTg1MzEvLi0tLS0tLS4uLi8wMDAwMDAvLzAvLzAwMC8vLy8uLi4tLSwsKyopKSosMj1cyLasp6Kfnp6d
    np6enp6enZybm5ucnZ+kqa61vMLHyMjHxsXGytDa7WJSTEhFQkFCQT8+PTw4NjQxLy4tLCwrKywsLC0tLi4vLy8vMC8vLy8uLi4uLSwsLCsqKiopKCcmJCMl
    KTBFyK6jnZqXlpaWl5iZmpqamZiXl5ianqOrtcPda19m8dbMycrO3WhPR0E/PkBER0dGQz45NTEuLSwtLS0tLi4tLCwrKywtLi8wMjIyMjAvLi0tLCwsLCsr
    KikoJiYlIyEfHyAlLk63pZyYlJOTk5SUlZaWlpaWl5ibnqauvNdfUlBRXH3t6t3Z4O3ufWpt/fJ9Y1NHOzMvLSspKiopKSoqKikqKyorLS4vMjU4OTo7PDw6
    Ojo5NzY0MjEvLS0sKikpKCYkIyImLk21oJiTkJCQkZGQkI+Qk5ecoaq0wttVQj09PT1CSEtOXObNxsLBxM3Z6G5SRDoxLCclJCQkJSYnKCkqLC0vMDM1Nzk6
    PDw8PT49PT9APj09Ozg2NDEvLSwqKScmJiMfICc6vZ+Ujo2Njo+Qj4+PkZadqLrsSD05Nzc7Q01c69LKwbu1srW9yuNPQEJDOzMvKyYkJCYpKy0vNDIwNDQy
    NDc2NTUzMDAxMjQ3OTs8Ojk8OzY2ODUvLS0rKCYlIyAhLd6omY+NjY+RkpGRkZKXnqvBXDwzMTU/W9vLwL7Buq2npaaqs85GOTYxLi4uKiYjIyQlKTI7Oz1C
    Pjc3OTk2NDEvLCoqKywuMTc6OTs/Pz4/Qj46NjMvLSopKScjISY8sJyRjY6RlJSTkpOXnavlPTYuLTl2xb27ubOtp56bnKKruvA/My4sKCQiIiAgIiguNTtD
    TkpCR01EPDgzLysoJykpKCsvMDE3PD9GR0VMSDw4OTMuLSspKSciICdCrJiPjY+RlJSSkZWbp8Q+LSgqMUB0ycTIvK6lnZqbn6iyylQ9MywmIR8fHh8lKy84
    R1Bb7NbR1/xYSjsxLiwoJicoKSotMjY7QkxVXltST0o+OTYyLisqKikkISdGq5iPjo+SlZSSkpadrOAyJiImMENs6XZzyq6gnJucoay7zWlCMyslHxwcHSEm
    LTU8Q1XZw769vsr5VEM4MS0qKCcmKCwuMjxFS1v28OHealNOQDg0Mi4sKysqJyQuvZ6Uj4+RlpaTkpadp8EwIB4hJzhw3llK3q+hnJiZn6qywWZFOS4mHhsb
    HB4kLTE2QVPsxr26u8PXb0g6NjAsKykoKSsuNDxBTGB+6+Li811NRj01MjAuKyorKyYkMLecko6NkJSTkZKUm6jENSEeISo6aOdgXdCxo5uZm56mscZtSjwu
    JiEeHBwgJiswOUVVbc++vsPG1FlGOzIuKygmJycpLDA3PkdPbOjo731eTUA6NjMuLCwrKSknJTKxmpGPj5GUlZKSl56pwzMjICcwQurJ2HDDrKKdm5uep7S/
    2kI0MSogHR0eHyIsNzg+bNnTx8HAyHNPSDYsLColIyYoKCowODtEWvvv8OPfYUhGQDYwMS4rKisqJyU0s5yVkZGTlZSSk5idpr07KSYqNlLYzNDPuquhnJmZ
    nKGrs8RaPjUrIR4dHR4hKC0yO01o7tTIy95zUD81LysnJiQkJSgqLTI6QUpUZXz9aFFLRzszMzIrKSsrJyQmO6+clpKSk5KRkJGVmqO7QC4sMD9c6Nray7ep
    oJyamp2iqK660Fg8LiYiIB8gJCgrLzY+TF/84d7/Vkk+NS4qJyUjIiMlJyotMjg+SVVaV1VNRj03NDEsKisqJiUlLOSlmpaVk5KSkZCTl52q0jwyNj5MaOTZ
    zLyupJ6cm5yfpamuu9VTOiwnIyEiJScpLjM5QFFmbHxuUUQ8NC4qJiQiIiEiJikqLjY7P0dPUUxIQj04Mi8uKykqKSUlLWKtnpqYlpSTk5OTlpyovVI+QUdR
    5c3HvrWsopyam5ydo6mtuM1rQzEqKCcnKCotLzM3O0NHR0dGPjc1MCwoJyUjIyMkJikrLC80Nzk7Ojw7NjIwLy0rKSkoJiMiLFO3qaCcmZeWlZSUlZmfqrW+
    wcG8sa6urqyoo56cnZ6foqmutbnB1F5HPTk1MjIzNDU0MzU4NzU0NTMvLi0qKCgnJCQmJiYnKCorKywtLi4uLSwsKyopJycnJiMiKTrlu66nop+dnJuamZuf
    pamsrq2qp6ampaalo6GfoKGjpqmsrrG1ur3F2WZWT0c/PDw6ODY0MjIyMC4tLCspKCcmJiYmJicoKCgpKioqKysrKysrKiorKyoqKiswPVrXw7q0r6yrqqmn
    p6mqqqmpqKempaWkpaWkpKSlpqeoqaqsra+xtbm9w8vS3PxdU05IQD48OTYzMS8uLS0sKyssKysrKysrLCwrLCwtLS0tLS0uLi4vMjY7PkVNV1934tbNyMTD
    v727uri2s7Cvrq6trK2tra2tra2ur7CxsbO1tre6vsHEx8rN1N7wcF9YUEtIRkVBPz49PDs7Ozo6OTk5ODg3Nzk6Ojg3Nzc3Njg5Ojs6OkBIS01SXF1lavfl
    3M/RzsvHxsbCv7u6urq4tre3uLi4t7e6uru7vb6+vr7AwsfJzc/Q19fc4PT7e3NfWVhRTkxLSkpJSENGR0RBQEJBQEE/QT9AQT8/PkBBP0FAQz9CQ0xZWF1e
    aGJwbPfo3N3W1dPOz8zKycnGx8PFwsHDxMXEwcXGwcXGysrIy8vOztHU3NPd4OPw23V3ZGZtX3BZV09RT01SUFFPTktLSk5OTElMTktMSU5PS0xLTFFOUVBS
    UlNfWmxc53dufPXn297b89jW29bSydLPzs/Qzs7K1cbQytjMzM/Y1tDW0NvV3+zY8ODw7+x4a3X38l1mVWVgYGFbXlJXVFhlVF1QUlxNWVxXWUxXVFdPXlVe
    WFFYU1hdW2BbYG1aZl1mV/Z53M7a4ejn3+rc1tnP0tfWz9Xa3NjR2dTg2Nfd2+Db59774Obq6e1863Dr8vj2bXhvaW1yZGtp7uvt62Vh+X5+99lr8mpse3Pe
    bPDy7uRt2l78dfPy/Pduenf0Yf/t8fJ4aX5u9n5xbv1sdOz07372Y3RocXHtb/Zx7N99eWrxdXx2bvt55+Zm3XDxX/d39Obp8Hb2aHpr/Hzlcepf6nto9W92
    cO1uemr58W3Z4Wv3YGlt+vB2ZvvtbuX++3xz+GvuWW5+6eTz3PZe/H5ea3Ll4GXedPB13e18bmZz8unqc2tw82z37WFzXffv6XV8cGtzXf3z3/5v52/0XfLd
    +X365v128etm4Fvs9/Z1+eLvaGx2Z1voaeda6uzp+/p5ZnTu3en3/Fxqau7bcHhmZnr04vn8aXf9cPT6+e5j62jb++d6amTva+1p5mlucXJ5b+x6XOBq3d3y
    +Xbzeltv3eft6txp9GjeU2Vhferz3H1eYlVzfmN4cOTe3d717Vvqa+dc6njn8eblaG1dY15q/Xvn7PXV63v6X+9idc5m7l7z8uf6aV1SW1td1tLU6XNSTWfj
    0d3naXLe8NV99txdfW9u9OR27WJ2X1dRc+Xr+XRt4G3k61liYHP+5tX1evPlZFv523LgzujsV+1hVVt9/k5559F09XVnWfHpz+ne8OVUcVzc3eXc82ZwXXpW
    WFdv/3D85OVqUF/r2NzYz+F+ZmB87OPb6fZr4c3c5k9HRURY3NnO4FlfXFZaVF1r5dfI0crO131XdHbg2XXeXN5t71VRU1tiYHDc525qTktRXmpaWnlhWk1J
    Tk5dVWJtaWtRVFBcYdbq/GBmVGBf9d7wu7e4vszTWmLoxcHBvL3GzM/TZG7ays7JwsnbXW9OVVLo6N/k6XdYSUU/PT5AQD9AQT8/PTw7ODo5Oz0/QkRGR0dE
    QURHSkxOUVVPVVrhxby0srK2t7i1sK6sq6qqq6qsr7Kzs7Oys7S6v8fR3flvX1tTTUxIQj05NTEuLCsqKSkoJyYlJCQjIyMjJCQkJSYnJycnKCgpKSknJSUm
    KjNTvaykoJ6fn56dm5mXlpeXmJqcnqGlqaytra6vsba+yM3S087O0tvrbl9UST83LisoJiQlJSMjIiEgICAgICAiIyQlJycoKCgpKSkpKiknJSIhIyxLtKCZ
    lZSVmJmYlpSSkpSXm5+kqbC+ytX7Z9/O2HNjYVdTZ9/e7nNfVk9IQT01LSooJiQlJSQkJSYmJicpKiorLS4uLjAwLy0uLi0sLCwrKSYiICMv1qaZkpCRlZeY
    lpOQkJOXnaOqr7a/02pVUlpx7PZjWV37187Mz+JbTk5MRj42LyomJCQkJCUmJicoKCkrLC0uMDEzNTMzNjUyMzUzMC8uLiwqJyMjK2momZGOj5KXmJWRkJCS
    l56mq7C5xN9ZS0dLXPl+cu/azcTBxs/yV0xIRUM8MSspJiMiJSYlJScpKiorLi8tLjEyLy8yNDEvMTMwLy8wLy0tLCwpIyIoQbGdlJCQk5WVko+PkJOZn6ep
    rbK6xdxpVFJu2tfUzMXExsXEzfBaT0Y9ODMuKiYkIyIhIiQkJCYoKCksLS0uLS4vLi4wMC4vLy8uLi4uLy0sLSwpJCMpSLGfmZaWmJeUkI+PkZWan6Kjpqms
    tsXdcffRyMfJz93azsrIydxbS0Q9OTYxLCglIyEhISIjIiIkJicpKy0tLS4wMDAzNDExMjEwMTEwLy4uLiwrKCUnOL2ooJ2bmpiVkI6OkJSYm56gn6GnrrjH
    2s/AvL7H0eh+387JzuRYSkM9Ozs3LisoJSMiIyMhISIiIyUnKSorLCwtLi8wMDExMDAyMTAwMC8uLSwsKiUjLEy+raahnpuXlJCOjpGUl5mbnJ2fo6mzvLq2
    tbW3vszT1dPNytJ0UUlBPj07NjAtKicnJiUlJSMjJCUlJykpKisrKywtLS4uLi0uLi4tLi4tLCwsKyglJi9Wv7GqpaCdmpaSj5CTlZeZmpqanJ2hqKytrK2u
    s7m/ytfW1OZmWUk9Ozo2MjEvLCkpKCYmJiUlJCQkJCUlJSUmJiYnKCgoKioqKywsLCwtLCsrKSgrNUJgzL64r6mjn5yampubm5uamZiYmJmam5ubnJ2foqer
    r7W6wMzkX01BOzc0MC4rKSclJCMiIiIhISEiIiIiIyMjJCQkJSYmJygpKSkrKyorKyspKCgqLjdCU/DJurCrpaCenZ2cnJqZmJeWlZWVlZWVlpeZm56hpquu
    s7vH0+9VRj45NDAtKicmJCIhICAgICEhISIjIiMjIyMjJCQkJSYmJycoKCgoKCgoJiUkJSktMTc+TuTFuK6opKCfnp2bmpmYlpWUlJOTk5OUlZeYmp2gpKmt
    srrCzulaSD46NS8sKiglJCIhICAgICEhIiIiIyMjIyQkJCQlJSYmJycoKCgoKCgnJiUkJiksLzQ7SHLLu7CrpqOhn52cm5qYl5aVlJSTk5OUlZeYmp2foqaq
    rrO5wMzgYU1COzUwLSsoJiQjISAgHx8fHx8fHx8gICAhISEiIyQkJSYnKCkpKioqKikpKiwuMjY8RVjexbqxrKmnpKKgnp2cm5qZmZiYl5eXmJiZmpydn6Gk
    p6qtsLa8w8/qW0k+OTMvLConJSQiISAgHx8fHx8fHx8fHyAgISIjJCUmJykqKywsLS4uLzAzNjo9Q0tb7tDFvbizr62rqaelpKKgn56enZ2cnJydnZ6en6Ci
    pKaoqqyvs7e8wszcblRIPzs2Mi8tLCopKSgnJyYmJiYmJiYnJygoKSoqKywtLi4vMDEyMzU2ODo9P0NITllu5dXMxcC9ure0sa+urayrqqmop6enp6enp6io
    qaqrra6vsbS3ur3ByM7X5HZeUkxHQj89Ozk4NjU0MzMyMjEyMTIyMjIyMzQ1Njc4OTo7PD0+Pj9BQkNER0lNVFxncvDd1M7JxsPAvr27urm4t7a2tbS0s7Oz
    s7SztLS1tbe3ubq8vb7BxcrP1ODq/mxaVVFJSURDPz49Ozo6OTk4OTg4Nzg4ODg4OTs7PDw/P0NARERGSUlLS09MVk5bZ2F57t7eztHLycjEwMG9v7y/u726
    uru7ub64vbi8ubm8u727vMC9xcXNytHnzFjcUWJVR1NHSEZDQUY6QztGOkA/PD87PT4+PUA8SD5NP05CUEhRTVJQU1RcVWZcWVXmVG7e4dfQ3c/IzsfA17vl
    udK9xsDBxsK+yMHCxMTDwcPIxsrIzczgyG7Rfnp7e15tUVpQT09IV0tNTUpTP2BBWTrvN+Q6ZURPSk1LXULvP9tJWV1L4kvfTeROa07ZVvjtVcRp1cn8y9LW
    z8bdw8/KyM/Lz87KzdTD2MnXytzHbMBexujU7tl05ljeU+9edlVyTflKaVxMbkZeTlxRVlJeR+A6zT3xTk5uTVZuWVT/UFzwVG1gbFXyV+hzXdRLy0W7SMNb
    y2vS2eXHYM3Z8cj2zPXKZs3k5shOxGnP/9BgzU7KUdla62jnW+pP3lVvXl/zSNtH4Fda2ELNRe9fTu5eVv5nVttP40zNSNpcYN9U4FzlZ3nPTMpR4+5m5O5d
    2E7VUs5OxkbPWdth8GL2b1HISMpt+3tvfF7VUc5JzFPaXM9P4Vvj82fQTcE8vULMV+Fw7l7bVNtW1V3v4lrcUdld4VneXeJi9OdUx0jLXVzMQsFF0FbeaF3l
    833TW9xW5HP973DsdmjdVshIxUjZVOr5ZORleW9r2VXJS9Vg+Xj7fedXzEG+PcRgX9BU7+dPy07JS99+S8xM1FnIP7o4vkTKSL4/wFNOvkDDV1rVS8pMyEvK
    T89fY9dha/FdavNj21nt5l3dX/XpXe7tUMpkZc1Cxkvi3FTNWtRMyD/BR8tf/nDfSsA4tjS0OL5J2WnWSctM5/Jb1FjafF3RTMhH2PpQ1mF+1Wf02kXAP70+
    vkDJVGXPStF9VM5DxlDdanjn31DHS9x8UuRlWcc/ujSzNb1H0W/nZ+lyWurNQLg8vkTYWuFd1VLVTMtTZsg+xFJv3nLsX9JL0GFezkza3k3RWulk61/m4lW+
    PcVXW81P4tNFyl1JxEfMS8BBzU7MTcpIvTzIU190337031/yWtNLxk3MR9b8T8tT0/JJx03t3H7dSspC2NdHwl75WcY6uj3BX17z0zW0OsXZTsxaQ708yO3z
    X9z3Ut57ZGDEPbo+xlRp331bzF9zY9dLzvRUzkjo6UjEVNpXvTe/Tu1g0VrKTOPkXmnHQMlUUsRExHTeTdE/01bu3tbkX9JI609c5NltzW34TcZB08w9vExq
    1PdjzU5c3kvba99s3FTi5k3P81PY41nHW9blTttN2EnG+enmY1VSTm7MeMzdXN470EnV6NDfdd9e+l3x9l7YfGfTcFvPRNBM7ext1Hx28l7sWtjoad/4Xm94
    Zu5v3u166mP7W+Rm7+h25HN8eGbtb+b47/Btc2ly9Hfs7XL48l5+aG3w8e3r6nNtdWZw+m3meO/r/vH4c3lre234/fDs9ux6+3B2dHX6dvJ+fPRy+v9y+Xh1
    9nd++Hr7+Hj8eHX+ePz0+/P+/nh2dX59+/D98/x3+nR4+3f7/Hr8fXv+fHp8fXv8/Hz3ff75fvv8fP16/n3+fvx+fPx2fXt9//l8/n51fnl7+nrwePz9dvp4
    ffZ3+fx+/ft5+Xx8/Hr//33+/P58+Xn//nb7fnn2fXz5dn79ef36ffr+/Xz+fnv4evn9ef7/en7/fX78ev17ev56+/5+/3x6fX19/n78//37fPp7/f3+fn7+
    ff1+ffx8/vx+/f18/n19/n79/H79ff17/v97/Ht+/Xr+e319/3n9fXv9ffx9//19/v//+n7+/Xx+fH19/378/fr//v97fnv+//78fn18e3x+ff79fvx+ff17
    fn59/v1+/P5++f/9/n7+fv5+fXt9fHz9fv/9fP99ev98/v7/fv5+ff7//vx9//17/n7/fv1+/v19/v5+/f3//n5+fH19fn5+fv99/v5+fn5+/359fnx8fn1+
    /H38/n37fP/+ff3//f39/v///n5+fv7+ff98fH18fn19/v9+/35+fnx+fX59/n39/v37//z+/37+fn79//79fn3+fX59fn5+fX5+fH19fX5+fX19ff/9//18
    fHx9fvv1/Pb6/Pn6+319d3n5fn33fG93bnju/f/8/HP4c/f4c3Zzb3xwff74bXj/cXTu6uTk83Vya/fy/ert7XZ5/H33+HVufmxsbnhqc/1mcvF3anN899XP
    0uBZST9CV83Jw8ndV2FiX+rQ2d/K1VBHQDg9SVXfvr+9vMlyS0I+VNK9ub3QXEU6QUvZycLK6Eo5NztdzcC7w25VW1Jn39Df2d3tW1tPS1/e2MjEytxqTkdF
    SnD6zdb/3txdbdpbTuNpVVBHNj1r2cCys8LL1Fta8epg2dfi5W5PTExLT09RYF1XYFFJS1D8xry4vMjuUj9FWX3Jur7HyGZGQz47R9XHxMl1PTI2Q/q9srnJ
    yelOWNxjZu36QExp5dbFzehpTEVNZvb1eF1KRE933MS7ub/F1FxLRERDWtzN0OtLPDo8Qd+9ube61lRMS0lgy8XDur1qSUE7P3bTzMreST02NT9vz7qzuMlk
    QD9Y2MS5v+pPREJO5M7FyNhSPzs9RmTRxsjaUUA9P0zcv7u8x8nOfGBjWW3Q4tvP3eThaWVYVVZSQUc+O0Bb+cS+yM3WeGX24tHIwL7J2ltJPkJMX+rP0e5h
    XU9LXl5nYnhPS0VK+8++u7y/zlhFQUf8vbm0ud07LywvQ8q2sLS6ZzgvLzA/3sG2srfGclVISnnMxL7Dek9DPj5IWWzq/O9cUExOT2razMzIzNbn4W3zzci/
    v8drXE47PEI/Vez39dDpfHFQTlRT3dnHwL3P23BISUNDWNrIwL7SaU0/PD9e5Mm8u8HM8ElBRU3908XG5l9GPz5DSmXMzMvdXElJVvvHu7e5w9H/YV1lXVVV
    TVZNSUtFSE/pz8fP6mlWT2jv0MS/yNh4U0pVW/l+ZE5IQT9HTFx02NHea1ZYTk9QUlpZVmhk7NDVd1RGPD5HUeC1rKystM1LPT1BWsWwr7O7zU4/RU3dwbm3
    ucLdW0hNZtu+u7u/y25ORTw/Rk9bWVlPQjs6ODc8QURFPz88Ojk3Ojc7PkNCREdGRUJDRURHTfLKv7m2tbm9ytDazb21r6yrra6zt7i6t7OxsbK1t7e5u7y9
    v8LL2PFXTk5JREI+OzkzLy4sKyssLC0sLCwqKCgoKSorLS4uLi8uLS4vMjtMes/CvLm3t7a0sK2qqKalpaSkpaWko6KioqOkpqipq62tr7CztrrAytd6T0M9
    ODIvLSwqKCcnJSMkJCIhISEgICEhISEiIyMjJCYlJSYmJiovOEXyw7evrKqop6WjoZ+dnJybmpqbm5qam5uampydnp+ipqeprbG0usnfb04+NzIuKicmJCIg
    IB8eHh4dHR0dHR0dHR0eHh4fHyAgISEhICEiJCguPXG9rqein56dnZ2cm5qZmZmZmZqampubm5ucnJ2foaOmqa20ur3MeldIPDUvLCkmJCMiICAgHx8fHx8f
    Hx8fHx8gICAhIiIjJSQkJicnJiUkJCcuPWy7qJ+cmZeXmZmZmZqamJiZmZqbnJ2dnp+fnp+hpKaprbC4wdTzaEs8NzMtKikmIyEiIyEgISIiISIhICAgIiEg
    ISMjIyQlJSYnJycoKSglJCYsO+O0pZyYlJKUlpeYmZqam5qampydn6CjpKWlpqanp6qusbfD1vJVQzw5My0rKicjIiEgICAhIyIiJCUiIiMjIiIjJCQkJicn
    JykqKSkqKiknJiMkLknHq56Xk4+PkJSXmJqcnZ2dnZ2eoaapq62vsrGvrq6vs7m8wt1WST86NC8tKyglJCIgICEhIiQlJycnJygnJSYmJSUnKCkpKSsrKior
    KyoqKSYiIyxDxaqclY+NjI6RlZicn6KlpqWjpquxtsDY8Gpf8su8t7W0srnH22BBODUwLiwqKSgkIiMkIyQoKyssLzAuLS0tKyssLS0uLy8vLy4tLSspKSkm
    ISAmNdytnpWOi4qLjZGWmp6lqqysqqqvuL/hSz44MzY/W9DCubK0u8DPWEQ8NjIxLiwsKicnJyYmKCorLS8wMTAvMC8tLS8vLjAzMS8wMC4sKyooJSIfICk/
    wKiakY2LiouOkpaanqerqaqtrbC91V1FOC8vNT5J9cS6uLu9wdhRR0Q7NDQ0MCwrLComJyopKSwuLy8vMDAvLi4uLy8vMDMzLzAxLisqKicjHx4jL161oJeQ
    jIqKjY+Sl5uhqKmprK2vuMx6SzgvLi4yO0l8yL27vL/H3FxMRT04ODUwLi0rKigoKSkpLC4tLi8vLi4tLS4uLTAzMDAzMi4tLCopJiIfICk8xamck42Li4yN
    kJWYnaSoqqutsLfH7VE8Ly0tLjE7UODKv7q7xM7VbkhFQzw3NjQuLCspKCgpKSsrLC4uLi0uLi0tLi8vMDA0MzAwLy4rKSgmIB8lME+7pJmSjoyLjY+SlZqf
    o6aqrK2xu8rwRjcvLCstMjtM5cnAvb3FzuldS0Q/Ojo1MC4uKygqKikpLC4sLS8vLi4uLzAvMDQ2NDQ2NDAuLSwqJyQhISc18rOhmJCNjIyNj5KWmp+jpqiq
    rbK8zF9AMy0qKy0xPU/jy8C/w8nb/VRIQD47NTQxLiwrKikqKissLS0vMC4vMC8vMDIzNDQ2NzMwMS8rKionIR8jKzjlrZ2Wj4yLjI2PkpaboKKmqqyttcTY
    UjovKyorLTE+WPXMwMHFydP+X09GQj45NTIvLSsrKioqKystLi4uLy8uLzAyMjI1ODc1NjYxLi0sKiciICQsPM6rnZaPjIuMjo+Sl5yfo6eprbK7yWpBNC0q
    KCksMjtM58zExcTG0expYE5FQDw4MS4tKykoKioqKy4uLS4vLi4vMDEyNDY6ODc5ODQvLy0qJyMhJC0/zaudlY+NjIyOj5KXnKCjpquvtb3YTjwxKiYnKCkt
    N0RV683KysvP2ntlWk5CPTszLi0rKSgpKikrLC0tLS4uLi4vMzU0OTw9Ojw9ODQxMC0pJiMlKjVXuqWblI+Ojo6PkZSYm52eoKWqrrvWTjktKSkoKCswOT9M
    XXLv9uDm9fTu/lZNRTw2MS0rKiopKSoqKSoqKiorLS4vMTY5OTs9Ozk4NzIvLiwoJSQoLz7csKGZlJCPj4+QkpSXmJqbnaGmrLjTSzYuKykqKywyOj1AS1ZV
    X3367eLf/l9QRD02MS4sKyorKioqKiopKiorKy0vMDI2ODg5Ojg2NTMwLy0pJiYrMkPPrqCalJGQkI+QkpSWlpeZm56jqrPIUToxLisqLC4wNTk7P0RKUVpg
    d+PncmRXSD46NjAuLSwrKiopKSgnKCgpKiwtLjEzNDU3NzY1NTMwLy4rJiYqLzpmuKiemJSSkpGRkZOVlZaXmZyfpay40009NzEuLjAxNDg5Oz5GSk1ZZnpz
    bGBRRz87NTAvLSwqKikoJycnJycpKissLi8xMzQ1NzU1NjQxMC8tKSYmKi89brqqn5qYlpWTk5SUlZWWl5mbnqKpssHtTD83MzEwMTI0NDc6PUFITFRmalxa
    VUhAPTgzMC8sKyspKCgoJycoKSorLS4wMjQ3ODg5Ojk3NzUxLy0qJykuOUzNs6efm5mYlpSTk5SUk5SWmJqdoaivu858TT46NzU0NTQ0Nzo7PURISk9PTEdE
    Pjo3NDEvLSwrKykpKSgoKCkqKywtLi8wMTIzMzMyMzIxMC4uLConJiozRu6/r6afnJuamJaUlJSUlJWXmZudoKaqr7e9y95oWU5GQT09PD09PD8/QD89PDk4
    NTIxMC8uLSwsKyoqKioqKSoqKyssLS0uLzAxMjM0NDQ0NDMyMS8uKysuOVrOvratpqKfnp2bmZmZmZmanJ2en6KlqauusLW6v8PIztv0a11VT0tJRkNAPTs5
    NzY1NTQzMTAwLzAxMTIxMTExMjQ2Nzg5ODk5OTo7PDw8PT09PT0/RU5bb+zay8O9u7m2tLGwr66tra2srKysrK2trq6vr7Cxs7S2uLq8vsLIztbd6XZgVk5K
    RUE/PTw6OTg3NjU0MzQ0NDQ0NDQ1NTU2Nzc4ODg5Ojo6Ozs8PD09PkBESEtOVV1s9+PYzsjDwL69u7i2tbOysLCvr6+vr6+vr6+vsLGytLW2uLq8vsHGys7W
    3u5wX1dQTElGQ0A/Pjw7Ozo6OTg3Nzc3ODg4ODg4ODk5Ojo6Ozs7PD4+PT0/P0BCSU5TWFpeZ+3Z1NDMxsLAvr27uba1tbSzs7KysrKysbKys7O0tri5uru7
    vcDHys3R1+L1dl9WT1BOSUNDQz87OTs7Ojo5NjU4OTY2ODo5Nzc3ODk5Oz08OTo7Pj49PTw+Pj8/QkxZZmV149XRzMO+ure1s7Kwr66tq6usrKurq6usra6v
    sLG0tre5vsTBvsjd6NTpY1lXUkVEQEA+Pj47OTc4NzQ1NjQyNDg1MzQ2NDAyNjY3Nzc0NDg4NDM2NzU2NTUzMzMzNDY3PU7x2c/AubWsp6eno5+fn52dnp+f
    n6CgoqWnqq2ws7e7vsnU4HhgWllPRkE/Pj4/Pj07Ozs4NjY3NjMyMTAwLy4uLy8uLS4vLi0tLy4tLy8uLTAwLS0vLywtLi0sLComKTRGV+G/t7Gpop+cmJWW
    l5aWl5eWl5qbnaKpqqyxuLvD3H1uVkxRWk9LTEpEQkVCPj4/PDYyMjIwLi0tKyssKigpKyopKSoqKywsKy0uLi4vLi4vLy0tLSwrKiknJyYjICAmMER+x7it
    pZ6bl5KPj4+PkJGRkZOVl5uhqK60uLvDy9DtXl1ZV/3a7XHvaE1LTkhAPTs3MS4uLSspKyspKCkoKCgoKSoqKiwtLS0uLy8vMDAwLy4tLSsqKSgmJCMiIB4d
    HyYzUMayqKCcl5OQj46NjY6PkZOVmJqdo6yxt8HOzs7Y29DO1drX0c/R1t37WkxDPDgzLy0sKykpKCgoKCgoKSkpKSoqKiwtLS4wMjAwMzUyMDEyLy0tLCsp
    KCcmJCMjIR4gKjhavKqhnJiTkY+Pjo6PkJOVmJyeoKets7vCy9bZ0dLRxr/CxsTEyc/c62dKPTo2LSoqKSYlJiYlJScoKCgpKiopKy0tLC4wMDEzNTU1NTY1
    MzIzMS4uLiwqKignJyYjIiMoMlDAq5+ZlJCOjY2Ojo+SlZmbn6SorLO6vcDGxsbEv727uLe5u73By9xnTkE5My4rKCYkIyMjJCUnJygqKysrLCwsLC0tLi8x
    MjU2Nzg5ODY2NTEvLy0rKysoJycnJSMhISYvP8+rn5mSjoyMjI2OkJWZnaCoq6yvtbe2uby8vb/BwL27vL29vsXN13NNQTo0MC0qKCgnJicoKCkqLCwsLS0t
    LSwsLS0tLjI0Mzc7Ojk6Ojc1NDEvLi0sKyopKCgnJCMkKjdiuKWblY+Ni4yNjpCUmp6kq7CysbO2tra4u8DL0tzt39PY2c/R3uR2TD88NS8tKykoKCgpKior
    LS4uLi8uLi0tLS0sLS8wMjU6PDw9Pz47ODg1MC8vLSsrKikoJiMiJSw6166fmJCMioqKjI6QlpyjqbC3tbKztLW2uL7RfVpIQUdOTlBh+PFxW05EOzUxLywq
    KisrLC0vMDEzNDQyMC8vLi0tLi4wMjY5Ozw+Pjs6ODQxLy0sKyooKCglIiEhJzJTt6Kako2KiYqLjZCWnKOstr28t7W1tba7xdpTPTUxMDM3PEJObePj7HBQ
    Qj06NDAwLy8yNTU3Ojg4OTcxMDAuLC0tLS4xNDc7PD0+PTs6ODMwLy4sLCsqKSckJCkzUrmlm5SOi4qKjI6SmJ6or7rGw7iysrO2wNlQOS4qJiUqLjM9UW3o
    1NlrT0M7NjQxMDEyNTg6Ojs8OjY2NTEvLi4uLzAzNjk6PkJBPj49OjUyMS8tKysqKCUiIicxX6+el5CMiYmJi4+VnKWuuMDGvLOvr7C5zlU8LysoKCszPU3i
    y8rLz/hOQDgyMTAvMTU2Nzk6OTg3NTMyMC8wMC8vMjU1Njs+PT5APzw6NzMxLywsKygmJSEhKTrTqZqTjouJiYqNkpmgrbzBxsm+tK+wtL7hRTQsKiosMkBn
    zsC9v8fiTDw0LisrKy0vMDI2ODUzNDMvLy8vLy8vMDMyMzg8PD5DREA/PTk2My8tLCspKCUiIyo8xaeak46Mi4uMj5adqbrN0MzGurOwsLPBYTwuKCcrMkDg
    vLOurrO+2kUyLSonJystLjI2NTQ0MC4uLSwtLy8wMjQ1Njg5Oz5AQEJGQj08OjUwLi0rKSYjJSo5x6aako6Mi4uNj5efrcLX1Mi8tLCwtb/kQS8oJScsOni9
    sa2tsr3eRTQsKCgpKy4zNDQzMC0sKyssLjA1OTo5Ojg1MzU2OD1ARElJQT06NS8tLSsqKCUjKDN+rJuSjoyLi42PlZ2ptsTBtq6rqay40ksyKSUkJy5FzbWt
    rLC830M1Ly0tLzM3Ojs3MC0qJyYoKy81Oz8/PTo1MTAwMTU7P0dOTEQ+OjIvLi0sLCwqJiUqOsmnmZCNjIyMjpOZn6q2urawrauuvHo6LSgnKS06XMOzrayu
    udVKOTIwMDI0Mi4sKCUiISAiJSkuN0BHREE+OTQ0Nzc5PUJFR0VAPjk0MzIxMTMyLywqKjRnr52Ujo2NjpCUmZ6jqK2ura2us8NONCsnKC06Vsy7tLCwt77O
    Vz87Ojk6OTQuKSMfHh4eICUpLTM7Pj48Ojg2Nzk9QEVISEZCPjw6OTc3Nzc2MzAtKSgvTrSelI6NjY+Tl5qcnZ+goqWqsL34PC4qKi44S9bDxMTAxc7O03hW
    T0hCPzoxLCchHx8fICQoKi0wMTI0NDM1Nzc7QUNDRUQ/PT08PT09PDs3NDEtKCUnL2GsmpCNjY6Rl5ucm5qam56ksM1KNSwrLDE+XtjMzuJkYPrWyMPEznJK
    Pzo0Ly0pJiMiIiQmKCstLi4wMDAzNTY5PD0/QD08PT08PkBAQD46NzQvLCgnLEO5oJSOjo+Sl5uamJWUlZqisew+NzU4PkpYXVlYVU1NbNXKwsDL/kxAPTs5
    ODQtJyUjISMmKSorKiorKysuMjIyNzg1MzY4Nzg8PTw8Ozo4NDIxLSknLD3FpZmTkpSXmpuYlJGRlJqks83ezMLAwc5hRD5BT23bxb7I199hR0RJSEdHPTMt
    KCQjJSYoKysqKSgnKi0uMDY0MDI0MTI3OTk6Ojk4NjQ1MzAvLionKC5JuaSbmZudnp6blZCPkpieqrKwqaOipq2/X0hY0L64t7vLZU5OVFll8HlNPTcwKygp
    KyorKyonJiYnKCstLi4tLCwtLS8xMzMzMjExMTIyMjEwLy0sKikrMkfOtq+vsrWzrKOdmpqcoKaop6Ofnp+jqK2wsK2sq6qssLW3u728vcLHzd1qUUU+PDk3
    OTk2MzEuLS0tLi4vLi4tLS0uLi8vMC8vLy4uLi8vLy8vLi0uMztGWm9pX23bxLevrKytrq+urKqoqKmqrK2trKurrK2ur7CwsbO3ubu9v8HGzNjtcGFZVE5I
    Q0A/Pj08Ojg3NjY4ODc2NTMzMzQ1Njc2NjU0NDU2Nzc3ODo8PkNIS09XX3nf083JxsTBvry7urm6ubm4uLe3t7e4uLi4uLm5u7y9vr/BxMfL0Nbc5Ov0cmJZ
    Uk1MS0pJSUZEQUA/Pz9AQEBAPz4+Pj9AQUFBQEBAQEFDREVFRkdKTVJYXGFnbvvo3tfSz83MysnHxcTDwsHBwcDAwMDAwMDAwMHCxMbHycrLzc/U2d/m7fZ7
    b2dfW1hWVFJQT05OTU1MTEtLS0pKSkpLS0tLTExLS0tLS0xNTU1OTk9SVllcX2Jnbnzw5t/c2dbU0c/OzczLysrJycnJycnJyMjJycrLzc7Pz9HT1djb3+Po
    7fP8eG9qZmNgXl1bWllYWFdWVVRTUlJSUlJSUVFRUlJTU1NTU1NTU1RVVldZW11fYmZqcHr47+rm4t/d3NrY19bU09PS0tLS0dHR0dHR0tPU1NXW19ja3N3f
    4+fq7fD2/XlxbWpoZmRiYF9dXVxbW1tbWlpZWVlZWVlaWlpaWlpbW1tcXF1dXV5fYWRmaWttb3R5/vjy7uvp5+Ti4N/e3dzc29va2tra2dnZ2tra29vc3d7f
    4OLk5+nr7vH2+356dnJvbWtqaGdmZmVkY2NiYmJiYmFhYWFiYmJiYmJiYmNjY2NjZGRlZ2hpamxtbnF0eHz9+fXy7+3r6ejm5ePi4eDg39/f39/f39/g4OHi
    4+Tm5+jq6+3u8PP2+Pv9fnt5dnRycW9vbm1sbGtqamlpaWhoaGdnZ2dnZ2dnZ2dnZ2hoaGlqa2xtbm9wc3V4e33++/n29PHw7+7u7e3t7e3t7u7u7u7v8PDx
    8/T19vf4+fn5+fn6+vr5+/v7+/v8+fb5+vn6+fn8/n57enx6dHZ6eXRvcX72e2dp9ePuemtlbXt04dfhblpc4tHfb2js2O9WV9jM3VdX6c/PXEE+RGDIz0tF
    177KaUruw95aecfQelJZ2+hOSVJy6d9zaXv2UEBhzdHkbe/x52zXwrrLVlxpbF1STOfI7FZP08XXWEdAV1Y/TMq/4H3qc1hTRD/XyW9twb/Awks4V8PM2GF4
    x85LQEr20F9FS8/V0t5aSVJ2WuPLzc3bYEZszcNdO1DSvs5JPF3NYjw948C/z0VsvMdfTv7Uy8hwTfpWVNx6QlloS+rGxF4/P1bdy+9Q3Mrd2WNZ4tLPWU1W
    U1FyzWJ0bN3S1+3fy83LeW3Dx/JIRFraWTo/WcjQQUdWYlr97cO97vxMRdvK4ebP2t36TNbb5k9a/b/uQ1fGzDw4RODP71JUy8jtcP3Iy+ZuaNLDxnFU/Op2
    8Ew9S9d3VGFEUf7wa1hNV9O9wFtHYFdTz8jex9bX297j22BFXsbC/jtK6eNsQUJO4lVbzcPdUfLKu99Pd8rF7ltR2s7eUE7qWVdKSmZscD89X9nNUUxOxbzG
    WGvDv8zO5WFr3uRXe91hQUD61NY+POTAY0pf2sneRl++v1hZ4cvRTVRK5u5EQl77SVFLaGFPWENp1kdPZn3tc0tQ1uDcTkhlW9xbXlVWUrqq0Etdv7K+xN3u
    w7/E0czM2sjT22HqyWbb1mhh7tz263NiW1lvd1FOSUZNWUw+O0RKST45PUZBPUc8PkJDTkdERENMZVhBQVVtWk9vwcfPy8i9uLe7ubCvs7Ozr66vsbWzsbK5
    vbq7xtHUztTvUUlMS0c/Ozc5ODUyLy8wLy4tLCwtLSwrKywtLCssLi4tLi4vMTIwLzA0OEBFRU570MO7tK6rqaain56dnJubmpmanJycnZ+hpKitsrS5yl9N
    SkQ8NC4sLS4rJycpKCgnJSUoKCUjJSclIyQkIyMkJCMkJSUkJScnJSUmJicrLzE0O0ZswLWyrqaem5qZl5WSkZGRkZGRk5WYmZ2hpam0xuJQQDkwKigpKSYk
    JiYnKSkpKy0tLC0vLy4tLi0tLSwpKSoqKCYnKCgoKSgoKioqLC0pKCwuLjEzMT3Mtre2rKKbl5WVk4+Oj4+Ojo+SlpqbnKGuxNxlPy4pJyQhIB8eHyQmJCUr
    Li4yOTc3PkM6Njs8NzIxLy0tLSooKiwqKSstLS4xMTA2Ojc1Ozs1NDIsLD3BsbS4rqOalJKTko6Oj5COjo+TmJ6gn6W8TkM6LSYjICAhHx0eJCgpKy4yNz5E
    P0FQUT88Pz04NDEuLSwrKikoKSopKiwuLy8xNjg2OT47Njw8MjAvKS/FrLa8raOclJCTko6OkJGPjo+UmqGko6nCTTwyKiUhHx8hHx0dIykrLC80OkJISU1b
    XU1BP0E8NjUxLCwtKicqKygpLSwsMDU0Njw/Pj9ESEE+Pj03LywuTrattbmrnpiUk5OSkJCSk4+Pk5qfpKepsPY5My4kHx8fHh0cHB0iKCkqLjQ7QURLa+tb
    TU9OREI/OTAvMC0qKiwqKCosLC0xMTM3Ojo/QD5BRT48PDkzLSs6xLS9vrOqnpeVmJWRkpSSj4+PkpidnJygq7vaVj0tJygnIR4dHB0gIyEhJSkqKy4zNzg4
    Nzk8PTo5OTUyMzIvLi8vLi4wMTI0Njg4Oz8/PUJIPzxBQTgyMTZNxr/P0ryto56dnZqZmZiUkZCSlZiYl5ibn6SqsLvM7F9JOC4rKysqKSkoKCgpKSorKyss
    LSwsLS0tLCsrLC0sKywtLS0tLi8zMzEyODs5ODo8PT08Ojk3OUV12uPq1sK1raupp6Wkop+enJydnp6dnp6goqSmqaytr7O4vcTM0t5yXFNLRD89Ozk3NDEv
    Ly4tLCwrKysrKiorKysrLCwsLS0tLi8wMDI0MzM1NzY2OTo6PUNGSE5caubNxsK+urazr62sq6qpqKempqanp6enp6ipqqusra6ws7a5vL7Ey9Pe/l9VTUdB
    Pjs5ODY0MjEwLy4uLS0tLi0tLS4uLi8vLzAxMTIzNDU1NTU2ODk7PD4/QUZLUV1w69vQysW/vLm2tLKwrq2srKuqqqmpqampqqqqq6ysra6vsbO2uLu+wcfM
    1N/2aFpRTEhEQD48Ozo4NzY1NTQzMzMzMjIyMjIyMjIyMjIzMzMzNDQ1NjY3OTo7PT9CRkpPV2F65tnPysbBvru5t7WzsrCvr66ura2tra2urq6vr7Cys7W3
    uLq8vsHFyczR2eL0bmBYUk1KR0VCQD49PDw7Ojk5ODg4ODc3Nzc3Nzc3Nzc3ODg4OTk6Ozs8PT5AQkRHSk1QV11neO7h2tTOy8jFw8C+vby7urm4t7e2trW1
    tbW1tba2t7i5uru8vb/BxMfKzdDX3eb2cGRcVlFOS0lHRUNCQUA/Pz4+Pj4+Pj4+Pj4+Pz8/QEBBQUJDRERFRkdISUpLTU5PUlRYW15lbHf26+Pd2dTQzszK
    yMbEwsG/v76+vb29vLy8vb29vr6/wMHDxcfJy83P09fb3+bu/XJpYl1aV1VSUE5NTUxLS0pJSUlISEhISEhISUlJSkpKS0xMTExNTU5OT09QUVNVWFtdXmJn
    bXX98uzm4d7b2NXT0M/OzczLysnJyMjHx8fHx8fHx8jJycrLzM3Oz9LV2Nvd4OXs9H50bGdiXlxZV1VTUlBPT05OTU1NTU1NTU1NTk5PT09QUVJTVFVWWFla
    W1xdXl9gYmVoa25yeP/58+7r5+Th393c2tnY1tXU09LR0NDPz8/Pz8/Pz8/Q0dLT1NbX2dvc3uHk6Ozw9/54cm1qZ2RhX15dXFtaWllYWFhXV1dXV1dYWFhZ
    WVpaW1xcXV5fYGJkZWdpamxucHR3e/769vLv7evq6Ofm5OPi4eHg4ODg4ODg4eHi4+Tl5ufp6uvs7e/w8vT2+Pr7/P3+fn5+fn5+fn7//v79/f7+/f39/v7+
    /v7+/v7+/35+fn19fH19fX19fX1+fn5+fn5+fn7//v7+/v7+/v7//35+fn5+fn59fn5+fX19fX19fX1+fn5+/37//v7+/v39/v79/f39/v7+/v7/////fn5+
    fn5+fn5+fX5+fn1+fn5+fn59fX5+fX1+fn1+fn5+fn19fn5+fv/+/f39/f39/fz9/f3+/v7+fv7+//5+fX19fX18fH19fX3+fv7+/v59/f99fX7/e3t+fv77
    /n17ff92fn17fnl4fvj+fH77+335/P76fvz5+X33+Pr9ffZ7c3n9cvVzeftd6W/88WPjd9leXtfxdVLS8lbT2GZOyuNeUmTiS+tgRclpVcj8Ude3SkHawNZB
    t8lA2d5pQEDI+Tw8yfVQzW3aVflfT/bG1VrQ09PN0FpsxWRiYlbZS9haXs06zVlQ7V3k9FtO2f3Mz0rI1FlTw2t3Xs3uSzexYDC73GlMO7hpRrnGNU66YFF8
    xr8z3r5S/s7r30BN5FXQaUzGSkxg2cdr0F/7S1i92lryy1I9asnIWeFSWVpNVOO/Td9+P8l+sUlJudi8LWm23Nk+zjZ3vjpMTrhNL3LZUPC8TTy50s/pxrtJ
    c+hI1LngQN9GWN/b0Vk8cVdPTFa5YlZZ+8VcwslGSMm+WHdax8Y56sbPci/wY0dD58s9RcjLSr2sYklO2LlA4szaRk1gTs7WzfQ7Vd88S8Pe1HROVttUtbhO
    zEo7VcLEb1nQ/To6buzHvVQzTNbbxTvLr2LjcFzCyK0/Ln7NPTrq5E3PZ1UuuLJoe07xTOPCS9XPz105ScDLy3FQQdW888zLw286Rz/7v+xIPj1x+sa6cFbP
    PzZXwq7OU+08aLm4wFN31jY1fcrXQ0dA5FPUxUfJzszJO8PJQUH/vMdCSlNGzMPfT+3OUjLrrrNcQe1Xy8fzTV1oSyw2u7ZVYllOzmq911i1SD5G5LLp4d7d
    1UrmW93ROUhAR8rdS1zPycZKULDTPkFHzsK5+UBX9Ote11naezcwc6uy9d0+TdHK2UnIzTAxTs7IvNYwSLm430TGuVo73Ohp3clCM2i4yTtNz1M5WM3oycVn
    TD7suLfbX3JAWWvhztW94jcvW7rN5lVMS2LuZ8exuWk5O2HP2ElJXMpZN+S3vMpbVEFNuNE4Qc3CRjfit8TNUTdwz8zWQ3nCyk4917nLPzlJc8fKSkPMzWNa
    bsvJ80tLZMXGPzXUzc/L18REVNVJTM27Yjk828fQum88Tb3CV2pad11IOlK3vUg4RevWx18+TuBONDfavHY8Ozg/W05EPl3hUkA99cvfPjRM3HxHXul1y9pM
    vZ6jyPzQxcrZxL7AxelB8qiptLm9sbO+ydPGzd9r+Mq+vL/DxdX2VUpGQUZTRTIxNjY4Oz5BPTYxLisuMiwtLzAyLS45Pzs2NzEwNzg7P0hIREvWsLC1sbO8
    z9PKtKyrq62spqWpqaWnqausrauoqquusK6vtLW2vMDQbV9GPkFBPTk0MC4rKSgoKSUiIyYlIiEhIyMiIyQlJiUjIyUmJCUpLDdadObMvbm6ubSvr6+tq6ik
    oZ+enZybm5ucnJycnZ6enp+ipKWnq62wtbrCzuVXRD04MzExLSknJCAfIB8fHx4eHBwdHR0eHx8eHiAgHiAiIiIiIyYpLj39v62npaSkpqippqKgn56enp6e
    nZyZl5iZmpucnZ6enp+gpa21v9TwalxWTEE8NS8uLSsqKSgmJCIgHx8fHx4fHx8fHyAiIyQmJicnJiYmJygmIyIiKUC/qZ2Zl5eanqKjoZ+dnJycnZ+hoZ6c
    nJycnJ2fn6ChoaSrucr0QDMyNDU0MjAuLCopKCkrKigpKSYkISAhIB8fHyEjIiQnKCosKyosLS0rKSssJyEfJkC3o5mSj4+Ump6jpaKenZycnKGsrKeqrKeh
    n6Cgnp+jpKeyzk47LykmKCwtLCssKicmJyotMjY4ODUuKSUhIB8eHyMlJiksLy8wNDUxMzc2Ly4zMScgIClOrZuRjYyNkJmiqaupp6OfnqGqtcHP2sy9samh
    np6enqGrvfU7KiMhIiQlKS8tKCgpJiYpLzlBQ0hEOi4oJCIfHyAkJykrLzc2Mzc9OjIzOzcvLjEtJR8fK9KlmJCMi42Unaeusq+po5+foqu8ztDW5cStpaKf
    nJyepKm3Ty8qJSAfJSwuLC0uKiYmKi0vOENKQzs2LiglJCEgIyYmKCwxMzI1Ojk1NDc4NDAwLywnIR4kSKmakoyKi5GboqqzsKegnp6fprfOzc7my7Koo6Ce
    nJ2hp6/ZOS0oIiAkKi0tLi4sKCcpLDA2PkpKPzgzLSgkJCQiIiYpKSswNDIxNTYyLzE0MS4tLSskHx4qzKGXj4uKjJWep62yraWenZ6jrLzce+LNv7KnoJ+f
    np2irbvcPCsmJicoKy8xLisqKSgoLDU8PkZHPTQuKSYjIiEiJCYnKiwuLzEyMzIyMTExMC4sKykiHSA7rZyTjYqLkJuiq7WzqJ+enp+nueRhbWnduamkop+d
    nqClq7toPDAqJygrLS0sKyomJCYqLTI+Skg/OjMsJyUkIyIkJicoKSstLS0vMzMwMzY0Ly4tKyYfHij6ppmRjYuOlp+lqaypnpucoKi3501T6ci3qaOhn56e
    n6GmrbznQzMsKywrKSopJiMjJSksMD1EPz08MywqKSclJSYlJCUoKCkqLS0tLy8uLi8uKigqJh0dLMSmm5KNjJCXmpyfn5uYmp+lr8xWc8zGvK2np6Whn5+e
    n6KpuNFVOC0sLSonJyYjISIlKSwxOj49Ojk0LiwsKSYlJSIhIiMkJScpKSsrLC0uLSwrKighHSNOrqGYkI6PlZmZmpqZl5icoq/E0dvYxrivrayopKSinZ2h
    pau43EY5NS8rKSklIiIjJCcrLzU3Njg3MS4uLCknJSMhICAhIiMlJycpKiosLSwsLConIh4iOremnZaRkpaYl5aXmJaXnKavu8jQxrq3tbCtq6ejn52cnqKn
    schuSTw0LSooJCAgIyMlKy8wMzc2NDEvLywoJyYhICAgHyEjJCYnKSorKy0tKyorJyEeJDnHrqOblpaXl5SUlZSUlpyiq7W7uLe4tbGxsK2ppqKfn6Clq7K/
    6lFJOy8sKyYiIyUlJiktLSwuLy0sLSwpKCcmIyIjIyIjJSYlJygoKCgoKCYmJCAfIy1CzrClnpyamZeWlZWVl5mcoKSlpaWkoqGgoKGioaGjpKaqr7jE3l5L
    Qj05NjMwLi0sLSwrKyspJygnJSQlJCQjIyQkIyQlJSUmJyYnJycnJiYnJiQiISYwP3a5qaOfnJqZmJaWlpeXmZydnp6enZybm5udnqCjp6qutb7N91FDPTs5
    NjUzLy0sKignJiQjIiIhISEiIyMjJCUkJSUlJSUmJycoKCgpKikqKikoJiQoLjhOy7eso56dm5mYl5eYmJmampqZmJiXl5eYmZudoKSpr7jC02pNRT87ODUx
    Li0qKCYkIiEgIB8fHyAgISIiIiMjIyMjIyQkJSUmJycoKCcnJyYlIyMmKzE9WMq1rKahnpybmpqampqamZiWlZSUk5OUlZeZm56iqK20vcvgYFBHPjk1MC0q
    JyUjISAfHx8fHx8gICAhIiIiIyMiIyQkJSUlJicnJycmJiUjISEkJywxPFnJt62opJ+dnJubmpqZmZiWlJOSkpGRkpSWmJqcoKWrsLrF1HpXS0A7NzIuKygm
    JCIhICAfHyAgISEiIiMiIyMjIyMjIyQkJCUlJSUlJCQjIR8fISQpLTVF5L6yq6ain52cm5uamZmYlpWTkpGRkZGTlJaZm56iqK2zvMbT7V9ORD04My4rKCYk
    IiAfHx8fHx8gICEhISEhIiEiIiIiIyMjJCQkJCUkIyIgICEjJyswO1TMuq+qpaGenZycm5qamZiXlZSTkpKSk5SVl5qcn6SprbS8xtLuXExBOzUvLCkmIyEf
    Hh4dHR0eHh4fHx8gICAgISEhIiIjIyQkJSUlJSUlIyIiIyUpLTI9VdC8sqynop+enZycm5qamJeVlJOSkZGSk5SWmJqdoKarsLi/zN1pT0U8NzAtKSYjIR8e
    HR0dHR0dHh4fHx8gICAhISEiIyMkJSYmJygoKSkoJycnKSsuNDxN4sK2rqmkoJ6dnJuampmYl5WUk5KRkZGSk5WWmZueoqessrrE0e5bSj86NC4rKCUiIB8e
    HR0dHR0dHh4eHx8fHyAgICAhIiIjJCUmJicoKCgnJygpKy0wNz9R4ca6sayopaKgnp2cnJqZmJeVlJSTk5OUlZaYmpyeoaWprbG3vMTQ7VpIPTcxLSonJSMh
    IB8fHh4eHh4fHx8fHx8fHx8gICEiIyQlJiYnJygnJygpKiwvMzlBUfDMvrewraqopqOioJ6dnJuamZiXl5eXl5iZmpudnqCipaeqrK+0ub/K3mBLPzgyLiwp
    JyYkIyIiISEgIB8fHx8fHx8gICEiIyQlJicoKCkqKiorLC0uMTQ4PUNNYt/Mwbu2sq+sqqimpKKgn56dnJybm5qbm5ucnJ2en6Gjpaiqra+0ub7H1ftWSD86
    NTEuLCspKCcmJSUkJCQkJCQkJCUlJiYnKCgpKissLS0uLzAxMjQ0Njc3Oz9FTFVbdNrPxb25trOwr62rqainpaSjoqKhoKChoaGio6Slp6ipq62vsra6vsXK
    1vhqTUlAPjk2NDEwLS4rLCspKigqKSkqKSkqKiosLCwuLi0yMDQ1NzU6ODs/Pj5BQEFIX1R9+d3iy8PAvbm2t7Swr66trKyrq6mrq6irqamrq6qrrKyvrLKu
    trO4ubzIxcf53GNjS1I+Rzk6OjQ3NC8xLzAtLDUpLzArLjMqMjAyMzU0NTc4Ozs+Qz1CSzpbPWBAYklCyjy/VPnIXMi+XLHLy6/etLiyv6rXqMG1qrWwsrKt
    zqi9rbi3tb66tM60zc7A+9XLR702vTZbTTrvOD5MMkNBMU41N0kyOEc0TzFNLuMt1TRLPkhFPGw9YE87yTfXQ1LdPNNMVmJU7V5c57Q1qzezWr2+y8S45r64
    xrDJt7vJuL29t8S/uOWx2rjOy7/zvFG3UufFQLw6vkVSaUbaP1dbPk9QPvo7Q1c9PMstvzNdQUpbP9405kVMek1M3j7nRN1J9V1aX1bsTeN5Y2fkScpFv0S/
    88vb8L1Ru93Myem2ULnby73Xxchwt1W7YcPN3tC/OrJbar04t0VkwkBdwTnkXWJO0DnAONhhO8lKRs5C1kDJOb81x0R2Xds/vjvKV2pXzTu+SOjcWmW8NLM5
    wFDmxzawMbhKT7pA28k3sjC5TeFJuDK4PsrwU9hbal/XdGTGPb89w0XIYnLYTNZb5njXWOnjRMBI0Hxf1mFOwT/ATdDvUspM/8tEuTbEX03RV81EvUTWWt1N
    z07d80nBP8hfcNRbTcNMZsZNVL45sznO3Fte0VlszEnX9FPU30fHR747w2dQwTu9SfnRWlDGSuXnYNxQaME8z9hR2E3KSMdAzcMurDPH1DmxNLxAwErv01pU
    y1Ruzldkxj/DS+TlbVzMSc1O22f0/fxj5G1f69A9ukDY6eRAu0VoujC7VWrfbeJUzltaxj23PuTRT35w1U7KQL5B0V3m3US6N75I49FJyE3QUddPyUzU9lHb
    4knISdHlScpqSL9ByFlSuC2uOs5vdNxQxEDKa067NbpJ5l7NSNFf4N5BvD/ITunaQr1BzmDk9lrVTMhL02Jq4vhb2FjQXOdc2HFPxEXKUOPvZ3rke2Vw3FjY
    T8xP3mroXHbYYV7OVO3odXJ04vBPyErQVM5V8Op5+2Pc9Fnb+WDu8nHeUtJb6Xtl2lTUVOT3Xdxc7G9x61bWWfnyXd9V3WBq51zpYWzjVdlQ2l3jfGXiYNtX
    3Xt57Xfjd/fobt1r5fL65WnYYN349+h14HDn+Pnz++tw63r59/h47m/wdXjtZehn9XVs8Gz+b3Z9ZfJlfHVreHBtcXBxb3Zn+HdsfnV4d3x3+nV9727ue/R8
    9PZ97n348H3tefD4/fT9+Pr++f78+Xz6+3XweP76evl4+nv7fvl9/Xz4e/74efz6d/J7fvV083b7ePp7dPBu+X57+3f5e/98ffx3+nn+/Hv6fX75dfZ6fP58
    fX5+eft9fPl2+Hx+/Xz4ffz9fvt9+X7+/v7+ff3//v9+fP17/317/Xx8+nj9fXz9ePt6fn56/Hn9fv3+/P7+/f7+//7/fv7//v1+/f19/H5+fv9+fP16fn1+
    fnz9ev16ff96/X18/f7+/v3+/P/9/X3+fv19//19+37+/X79fP9+fn59/n7+fX5+/37//37+fv/+/v//ff58fn19fX59fn5+/n1+fn5+fn59/n7+/v7+/v5+
    /v5+/n3/fv7+/f79/f1+/35+fX59fP99//9+fnx+fH17fX1+ff5+/v7+///+/f79//7+//3//fx+//9+fn5+/37+/f7/ent5fnz7fGpz5+hvd+/q/HBr/2Bc
    Znrj49vmde/69WVX99/NaVzqft3sXlfO0U1s2/5PTGLqS1bI0uNZ5NhxaP1hSudvW/jR5GbG/VfJyllY9+vw8Oz7Vk/x299RVsZaTf3Q01zp3Vfs989BSbxB
    UeJeVsJYSLpJwL85z9/czT9LwE1OvEo2vs5VT1zRSu89xkZet9fYU8S/T8n2Tlfy6EHBwOZKWW1KXUx3TWrNNbNI3E1j4FnlSbZb3dhEwE7+xtNtRrpMx0lf
    sEg+985WSr1EQOpJvU/Sw3EuvMIuv2bU6TRJtc5DuVZF003QV1+3PFhaX8JpUj/20bhb2sVkyUzGN7XZRmQusMVT513AN75SQ8/Zz0k4VLA+Ma5OPbkvwLwv
    s1I8ZczGXEVMr0dc1mTEcvzUR9JYylg/YdDwV23Xyz7QwktdsnLE9EzFyTKz3Ti2MNFPPMNEWON8Lrj7OrtxzNtCvb08xbtEWn3F5t9s3XbLtk7Ozs9OxELZ
    TU9RK089NmEwLzYpNDktLzkuLy4wNS09NysvPjQ0Nz42OFA8M76/08TRsbWxoaytoKSnpqKdnqikoamko6eqrquuvLevub/T6/xVTFhJODMzLywtLCYlJiMg
    ICAfHx8eHR8hHh4gIB8iJCMjJicnJScqKSs6TE1cy7u4rqShnpuam5uZlpaWlpeYmZqbnJ6en6esq622urvG0NFoRkZORzs2Mi8uLSkmJiYkIB4eHx8eHR0e
    Hh0dHh4fICAfIiYmJCUoKScmJSQoNkxjzLq3r6SdmpeTkpKUlZWSkZOWmZueoKWqqqquvd5+z8ftSUpfVT88R0tAPDgvLC8vKSYnJiEgICAfIB8eHx8eISMh
    IiYoJyosKy0yLywuMS4qJiMqTby6t6yln5qVko6NjpKVlJKSlpmdoqirsry2rr1NSuToX2deSERJSD8+SUw6Li8wLCsrJyMkIx8fIiEgISAgIyUkJikpKCsu
    Li4yMzAxMzAuLi4rJSIoSLqwr6minZmUkI2MjpKWl5WTlpygpKu1urawsbzhV1zo1dn/XFBKQj0/TUg4MC8sKSoqJiQkIiAgICEjIiEjJSQlKSspKy4tLC4y
    MS8wMS8uLS0sKiYiKEa7sa+ooJ2alI+OjY6SmJiVlZibnqSstLexra63w9n848/S3+D5Sz0+RUM9OjQtKyknJiUkIR8fHx8fICEhISIkJiYoKysrLC4vLjAy
    MC8wMC4tLSwpJSQsTMK6tKqjn5yXk5CPkpaYmJeYmZueoaiur6uprLO7w8zOzMvN0eZSQ0RLSD89OTAsKyooJyclISAhISAiJCMiJSYlJiorKSsuLSsuMS8u
    MDIuLi8uKywtLTNJ0r+4rqijnpuZmJiYmZmYmJeYmJmam5ubnJ6gpKmtsbjBzedQQDw6NTIvLSspJyYkIyMiISAgISEiIyMjJCUlJicnKCgpKiorKywsLS0t
    LS0sLCspKCsyO0Vc2sW3raiinpubm5qZmJeWlZSUlJSVlZWWl5qcn6OorLG5wdJpTEI8NzMvLCooJiMiISAgHx8fHyAgICEhISIiIiMkJCUmJycnKCkpKioq
    KioqKScmKCsvOEBLYs26sKuloJ6dnZyamZeWlZSTkpOTk5OUlpianJ+ip6yvtb7K3WNNQzw1Ly0qJyUjIiAfHx8fHx8fHyAgICAhISEiIyQkJSYnJygpKSkq
    KyoqKisqKCcoKi84Pkhd1L6zrKejn56enZyamZeWlZSTk5OSkpOUlpibnZ+kqa2yu8fYakxCOzMuLCklIyIgHx4eHh4eHh4fHyAgICEhIiMjJCUmJygpKisr
    LCwtLS0tLS0tLCopKi42PkhW4sS2raijn56dnJuamJaVlJKRkZGRkZGSlJaZm56hpquvtr7P9FhIPTcxLSsoJSMhIB8fHx8fHx8gICAhIiIiIyMkJCUmJyco
    KSorLCwsLS0uLS0tLSwrKikrLzhATWnPvLGrpaCenJubmpiWlZSTkpGRkZGRkpOVmJudoKWqrrW9y+ReSkA7NS8sKickIiEfHh4eHh4eHx8fICAgICEiIiMj
    JCUmJykqKistLS0uLy8vMDAvLy8uLCstMDhBUGjawbWtqKOfnp2cm5qYl5aVlJOSkpKSk5OVl5mcnqGmqq+2vcz1Wks+ODMuKigmJCEgIB4eHh4dHh4eHh4f
    Hx8gICAhIyMkJicoKSsrLC4vMC8yNjY1Njc2OTk1MjU4ODQxNUnUxL61raafnJqXlZWWlZSRkZKUlZSUlpeYmZyeoqerrrK8zN/vXUpAPTw6NTAuLSwsKSYm
    JyUiIiQjISEgICIjISEkJiYlJyosLS4uMjg6OTg9RkM+P0NGSEM+P0NBPjs5Ojc0Ptm7ubevqaGcmpqZmJeYmZeWmJudnp6eoaaqrbC3wM3Q2lxISEtJRkI+
    QEZDPTs7OTYzMC4tLCooKCcmJiclJCYoJycqLCwtMTU1ODw/Q0ZISExQT0tKS0tKR0NAQUNAPTs6OTk+Y7+0srGso52ampubm5qbm5ydoKapqKmttb3FydDo
    aVxOQ0FJTkhDQ0hNS0I/QD85NDIxLy0qKSoqKCYoKikpKywtLzEzNjo9PkFHTExNT1VQR0lPST08QD46OTc2Nzw2Ly8yO+61rrCto5uXlZWWlpaWmJqbnqWt
    sLCzv/1KTGd+Tj9AT2RgU1jp0t5oa+LfVTw1ODYsJCEiIh4cHB4fHh4fJCkpKCw3PTs6QmNoTkxeelpLREJFQDgxMzcyLi4wLy4uMS4qLEmxpaeqoJWOjY6O
    jo2OkJKUmaGvuLGyzjowPFpbQDxBV+vn9N/Mz/516+VaQjUvLy0mIB8fHh0dHB0eHx8hJCcqKy0zOTg7REhGTVhOS1NQR0RFQDw6OTc1MzIyMi8vMS8qKkKx
    pairn5SNjI2PjoyMjpKUmaCrrqyvxEU4RN3cSz1EZdvd7Xzr63RbW1tLOjIwLywnIyAgIB8eHx8fICMkJSgqKy0wMzU5OjxARUJER0VCQ0A8PTo4Njc0MjIx
    MS8vMC8rKDy2pqisopeOjI2Qj42MjpKVmZ+oq6uvwU8+T9PSUj9EZc/O9Gf/8WdsfVBBOTUvLiwnIiAhIB8eHh4fISIkJicoLC4vMzc3OT9BQUJFQ0REQD8+
    PDk4NzUzMjIyLy8vMC4sKS7dq6evrZyQjY6QkI6MjI+TmJygpaaqtWw/UM3MZEA7S9DK52lZW3XZ+lZIPDc0NS8pJSMjIyIgHx8gIiQlJicqLC4wNDU2Oj8/
    PkBCQD9APz05OTc2MjExLy0uLy0sLS0rKScyw6ert6uZjo2OkZCOi4uOlZqdn6CjrtNFP17P/TovNkzX1GZFSu/GxNRuTUlNU0A0LSkoKSkkICAhIiQmJCQn
    Ky0uMjQ2N0BIQ0BHSENESj49OTs1NzIwLy4uLC8tLCstLCgnMsSqrr2umo+OkJOTjouLj5ebnZ2do7RoP0N53UYtKjFJ4ftDOkfYwL/OY09f525GOC4rKywp
    IyEgIiIlJCQjKCouLjAzNjk+SUVBRU1IRktGPTw+OzU1MzAuLy4tLCssKysmJz6yqry9pJSOjpGUkIuKjJKZm5ubnanLRT5V8E0vJyo3WGxGODtlxL3H215q
    2M1nPzcwLi8uKSMiIyQmJiQlJiktLy4wNTk8REhDQk1MSkdIPzw8OTcyMS4vLSwrKyopKyomJTi6q7jBqpiPjpGVko2KjJGYm5uanai/TD5NbksvJicxRE1B
    NDVMyL7H3WTlzcffTjkxMjMuKCUiIiMmJSIjJSkqLi4xMTk/RUVHS0xKUE9GPz8+ODg1Mi4uLiwrLCopKikkKVqwtM+6n5SPkJWVj4uKjpWZmpman7LtRklb
    WjkoJCo7SEI0Mzl4wr/eXvzWyc5+PzU0NjMtKCUjJCcnJSQlKCouLjAvNTlAQkNBR0pJSk1DPT4/ODU1Mi4tLiwqKSopJiMqc7G0zbmfko6QlZSOioqNlZmY
    l5qgr95HTulTNCgmKzlIPjMwPPTEyOZn79DEyflDPTw7ODEsJycoKicnJiYoKy0sLjAxODw/OkBEQ0NJRzs9PTs1NTQuLS0tKikqKSYiKE+2tuC+opSQkZeW
    j4uLjpWamZeZn6/KXGPfYDMoJyszPTksLDZV6/FbS0/ZydFQRz0+PD0zLCkrKyoqKCYmKywsLC4uLzY5ODg7PTs+Pz05Ozw3NTczLy8wLSsrLCgkJTrEs87T
    rZiQkJWWkIuJjJKXl5SWnKm95OveXjcpJCcvNDArKS06VU9DPUpU3eReRENHRUc+NzI0NjM0MC8tMDAvLi4vLTAwMS4wMDExMjMwMDIxLy4vLSwrLCkoKCYg
    KfO2yVW3nZORk5eUjYmLkJSVlJOXoK66vL7QSTMrKi81MCooKzA4Ozg0NkJWUE1JTElrZl1JTElITUM/ODo0NzQvLiwuKywsKisqLCotKywsLSwsLSwsKy0q
    KioqJSMy1rja7LadlpOXmZWOjI6SlpWTk5ifqq+vtMNcOS8uMjQsJyUoKy8wLS0xO0FHRkZFW37lX2hkWV9jWkRAPzw5NTQuLiwtKysqKikpKyoqKiwqLCws
    KiwtLCorLCglJzrSvN7mr5uUlZeYkY2LjZGUkpCSl56mq6ywwGE4MC8yLyomJCcrLS0rLC84QT9AQE5Pee78X2Dzb2pZVkZAPz85MzEvLSwsKikoKSkoKCgo
    KCkpKigqKikpKSkoJyQnOcPBZOOpmpWWmJeQjIuOk5ORkJOYnqaoqq3Abz43NjgzKycmKSwuLCosMTg8Pz49SGZ9dGTvavXk5F5JUERBOTwyLi4uLCkrKCgn
    KScnJygoKCkpKSkqKiooKikmIyxcxNlOwqWZl5mcl5CNjpGUlJGQlJqeoqWorLpnQj07NzMrJCUoLCkqJykuNDg3OzlEWmpZb/tketnkUlFORD49OTAuLi0r
    KikoJycpJycnKigpKiopKSwqKCgqJSElOflqPlKynpmbnZuRjY2PkpGPjpCVmpyfn6Wtw3xFQUE8LCclKCorKSUoKzI0NjM4PkVSVllMXGJqXlxNRENAPDg1
    MC4tLSsqKSkoKCgpKCkoKSkqKikpKikoKCchJDbqdz9RuKCamp6ck46Oj5GRkI6PlJeZnJ+jp7DC8UxCPjksJycpKignJigqLC4vMTM4PD1BRktGS0tPSUhC
    Pz47OTU0MC4uLSwrLCsqKisrKiosKyssLSwsLC0qKCs/0s9Ua7alnp6fn5qVk5aWlJSUlZaXmJqeo6Wmq7fUW1BKOy8qKCYlJCMiIyQkJCcqKyosLjA0ODc2
    Oj09PD49Ozs8Ojk5ODU1NzYzNTU0MzY3NTU4ODc4PT8/P0BHbsrAwL64sKyqqailpKSlpaSkpKWnqamqq6yusLO1t7m8v8TJztfldV9VTkhCQD88OTg4NzY1
    NDQzMzIxMjIyMjEyMzM0NDQ1NjY2Njc4ODk5ODk6Oz0/QkNGTFls793RysK9u7i2sq+uraysq6qqqqqqqqqrrKytrq+wsrS3uby+wcXL0t3qd19WT0tHQz89
    PDs5ODc2NTU0MzMyMjIyMzMzMzM0NDU1NjY3ODg4OTk7PD4/QkNHS1FbaPXf1s7KxsG9u7m4trSzsbCwr6+vrq6vr6+vsLGxsrS2uLm6vL/CxsnN1d/3a2FZ
    T0tIRkE+PTw7Ojo4NzY2NjY1NTU1NDU2Nzc3Nzg4OTo7PDw7Oz0/Q0RGRkNGV3F8+PHe2NXIwr68vsC8tK+vs7Wyr66vrayvsq+urq6wtLi2tLe9vLu/yc7U
    1dp+W1FQT0dDQz89Ozk5OTYyMjQzMjEvMDMyMC80NDAwMjY3ODU2Ojk4OTw9QEA7OkFFPz5CQE7P0ufPwL29tbSxr66sq6mlpaanpqSipKanqKiqrq2tr7S4
    vcC+ydt5XU9JRj49OjQyMDMwLi4sKyssLCsrKyopKSotLi0rKywuMzQwMDM1NjU4Oz48NzQ6Rj83MzM3RvthXO3Jv7quqamopaGenJqZmpqYmJiXmJudnZ6g
    o6iutLe+2U5IQTkyLiwrKyonJicqKScoKSwtLSsqLzUxLC4yMjIwLi4wMS4tLi4tLS0sKyssLCspKSorKiglIyUvQEc8O1m5qaSlpJ6ZlpSSkJGQj46Oj5GV
    l5iZnaKpsbu/2UM0LyonKCUgHyEgISQkIyYrLCwyODc6Q0dGT1JGRE9OPzw9OjU1MS4sLCspJycmJSQlJSMjJCIhIiAfKkZKNTjtsqSfo6OclZKRkZGQj46P
    j4+UmJiXm6Gqsr3AykkvKyonJCMgHh4fICEjIyQnLC8zNTo/SlpwdWl16ulwW1JMQz48OTMvLy0rKikoJicmJCUlIyMlJCEgISk8TzgxWLGmpaemnpeUlJST
    kpCPj4+RlJaWl5qfp66xtsRMMCsrKCMfHhwcHR4eHR4gJCYrLy8xPExPVXB77t7Y3vVfV1lNQT48NjIyMC0sKykpKScmJiYlJCQlIh8hLT04LTNjtKmqrqqc
    lpSVlJKQjo2Oj4+Qk5KSmJ6kpqquwkgzLy4qJB4cHR0dHR0cHSAiJSgqKzE8QERJVVl53uBuYHVkWExJQDw6ODUvLi0sKSkpJiQmJiMjIyIgHyApOzkqLvyz
    ra2urJ6VlJiWko+Ojo6PkJCRkpOWnaGioqu66EI6OjMnIR8fHx8eHBwdHyAjJCUoLDI3Oj1BSlT4bFtXbWZTVE1DPD48NjIwLiwsKykoJycmJSUjIyMiHiIv
    OzIrNe2yrbG2qZyYmJmXlJCOj5CQkJGRkZSYnJ6goam6cE5GOTAnIB4gHx0bHBwcHiAhICUoKy80ODg/SVlXWFhXW1pZTEVCPzw4NzQvLi4tKiorKScoKSYk
    JiYiHyIqNDctLEC8rbS4rqCZlpeZlZCOjo6Oj4+Pj5GUmJudnqGsv/ZSRTotJSAhIB4dHBwcHh8fICIlKCsuMDI2O0BHQ0RHSkhKSkI+Pj87ODY1My8vLy0q
    LCwpJykpJCQnJB8fJC02LykwerWwuLiqnJeYmZeTj46PkI+Pj4+Qk5eZnJ2fprPF035KOC0nJSUkHx4dHR4fHx8fIiUoKiwtLzM5PD09PkBCRERBPT0+PDk3
    NzMyMjEuLS4tLCsrKikpKCcnJyMiKC81Ly01Yby3u7qsn5uam5mWko+Pj5CPj4+PkJOWl5manqWuubzMZDovKyknIyAeHR0eHh0eHh8hJCYmKCstLzIzNDU6
    Ozw8PTw7Pj07Ojo5Nzc1NTMxMDEvLi4tLCsrKSopJiUrMzIwMDxfwLm8tquhnZubmpaTkJCPj5CPj4+Rk5WXmZqdpauvt8XzSDcwLSomIyEfHx8fHh4fICEi
    IyQmKCorKy0vLzE0NDQ3NzY4ODY1NzYzNDQyMDIwLy8vLS0uLS0sLCoqKzA2NTM4SPrMwb66raejoZ6dnJmWlZaWlZSTk5SXl5iYmpyeoaWprLC6x+pcSkI6
    MS0rKyonJSYlJCUkIyQlJSQmJycmKSgpLCsqLC4tLi4uLzEyMDEzNDUzNTQ0NzczNjU1NTUyMTM/Oz0+Qkdb1cjNwbm1r6mnpqWjn56cnZ2cnJqbm5ydnZ6e
    n6KlqKmqra+3vb7F0uFoVk5CPj04ODkuMTAuMCsuLCkuLSsqKysrKi0uKC4tLCo1LC4yLDE2LzQyMTE7MTk2MzozMj0zPDYyOjRrOlJCSlb+yNXNv8G4tq6v
    r6yqqKujpqikpqSkpaOmqKekqayjtaqss62wu7a8y7u+0cpJzk7+ZENEQTdRLUc7LjkxMC89LjMqOi0vNTExMzI2Lzk6MDw1OEAuUTk1ZjBCPzheNz1NQzRJ
    SjlLSj7mYS6rKb7QT7v10sLIv8Gvvrq0v6jArau+ranLpbersLCvt7Kvtru5ucG9usVuum3j1M9O4VBGWElK8THCK01NNFo9NXUq7Tc7RDtmLMUn0EI02zVf
    PUlbPkPvQ0FdQOE+Wk3rM707T9I6yDvuRORPU2lR6Uu7Stzz/r5byLpKtFS817nEybhiq1eu77q+z69Iq/HJsUGyxlStMKtAvEC4PslOwTe7N78yzkdP5jt+
    QE5eOug/XD9ZUTvHNN5ESdo9XmpHX1JoSm/rQck7ykhW0kxn0EXaSsw/uza/Uk7EQspJwTu3OsJO21LKTMR2ZM7CXMnJSLVIwsxxwWjNztnEZ8ZjynjY2nnU
    51rGRMVlXtBN2VXRSMdBzlTre1rPTMhFyE3l3lTbWXbWX8xFwD3Ebk/EPLs7zmxt3U3KRdZU3+1MvjnBS+nx3F7gYuvlY9df2FfdfF3OUNNS7VnbaeBTz0fM
    WGbjVNBX32Dl51fQVtpedstGzWLjblDDSbs7vUHoz03o303PWU/AObpA6tdGwz/CR+HsV8tNzFd11EjLXXrkbODsU8NBwEvh/VLHQ8dcVc5Kxkjffehf21lq
    znVU30/vcV3GQ8hYzUzVWt1WdfTjYfD5+XrXVdRT3npOxkbHSth671/dWXToUtBc01To72HPWF/KP74+ydA9uDu6PL1J6FVrzlDd3EPGStZb6mfrU9ZU7d1O
    0lHn0Ue+RMdV21j63mXse1TERMpgT8hAxUzSaXjcUc9I33B6fd/3WOX1Tr06vDm+SNbeYsk+vz+/StVa9WHZVsxMzGH8aOVja27oWc9Mykru2UvIP79Axk7P
    am913WHra1vKP8NTVMRK0NxKx0fTcHRd3Gt2b+b3a8tKvkDaWWXYdHRg69tIyU/UWeF8e1jqY9pa6XjdScxd3OFczUnm1kfAQMRFzVps2k7OTNF8VdBAvTzE
    WGTAObU7wk/t303VSsRQ1+Ba2WZl2Vj0zz+7Ors/zVb6ZeVp3VPfZmnXSbs5uj7S1krDSuXXR8FH0V/uY9drcGTkYHf2amXPQ79CxkXNTejyTbs5v0zVbOxW
    1W7ZXuBm4V5f2F3632rsad10eG1r4EzNT+TgUsxB0FXofObwbt1X53By31/n71DPX3bVTcM9vElewzm0MLQ702340km+P79Fz1pl4GnhVeTqW9te4mtl7F3m
    Xc5HyU7X60/HQL1Bx0jYUsdEvDu7QtRrZ9pcddlX5GXcTMxLyELCPr9Oy03WVOJXfNxP0Vbibd9a3U3FWW3PU9xa43zo/WfcUd9xaNdJyEbQaHztXt9hftdO
    yEnPXG3ZTMpNzlHd595UyUa/O7w7wD/JWPhufXF1ZfzVRr06uj7IWHXeYtNa4+5T0VLcbGzoXNpc2n5d0Frh/VrTTddR00/eb/B8cF7VTdBd/uvcTstJxUrM
    TtRL3vdjykK9PcJK3ttN01faVdniY99R0k3f7Vnu4FfcTc1LxkvLUt1ncOpw5/V39Pv+aeJa3l/naGTs83Tj81jJPbs2uELTbF3VTc9dVMhEvDi7R+fSRrw+
    wkvPSs9O8Hdo4GLf31XJQsxR3/Bf2Gpj1FXaXGHXXXDcVthY3nxw6nNh7mjx2UzAPcxVXs9by03EPb06ujzCSNVb8tdw3m10a2HcTM1M03Vp21Xabmvp+mPu
    bl3aUc1b3lvYWtRW1Vzkaepf8GHfUMtJy0rQZWfg6VzbTtZe+eF28eBr2lvaVO5sdPtr51nSVdhpdnxmfd5m5lvhWM5Ozlxx1UzOW+9n9FHUTtFe6V/OTs5V
    y0zbdHFd42zXWOBW1E7ESc/5S8xYVcZGv0LUcGlRzVfjYeX+SstEyV/d2UrS7VbVYPfjX3jsUt/1WdRh2mRd0VvaSdFW4vXbT85MykzObt9Z2EzOTc9heNlj
    Wt5Q1vvr00du91L6117fZ0/OV97KYvjlTNNcZ9lsZ+Fk8Xl5z1lu41x0/+fma9Fba1bSWm7vbNxR7GDfbM5uXff+8F7e6F57VfxRy0/FSs5qWvDZTMlZ5ulW
    233s2f3xYu5YeO5t3FV2+FPs6m7n3mdl5U7bX+fjYGTEP79yXctR7+Jf5+tIzE3TVM1ZYdpGzllcxkTm1knOYeFu4EvASdJvZ9/7XcZAzFpb3m/c10bFTWTU
    YdD9VM1H+tpVz27dXGhdaOfy7PVIzEPPX9Fb21rdZtZyzUrMdGjs+kzOTNBbYdv4YtZFx2DaUH37bFzUXOne7uxW0uL7XPVj607RTvju5GXUW9pSXM9i0tY+
    wULQ2k68amjNPeDPR7tDW9Q/21hlwkzo9kTaS8VP6txxYO721vHoyFtW01Lc1V3X907KbEbH/cz/Uc7uScxx69zcSU5t9tNO7tJDdkw8/Fbm8UXOS1Hg/u3M
    yPRt6svP3LjS0tXW2HLxxWJl22FqSWJpPlVJP1A7RjwwSDs8OzwzNzA6MzY5OTI4NzQ4Ozw4Ozs5PT4+Pz5FRUFFRT9DR0VN2Mq7ubOurKekoJ6dnZ2dm5ub
    m5ydn6KlqKuttb7S2mZLQDw4My8tKyssKykoKSgoKCgoKCcnJSYoJyYoKScnKCkoKisqKiwtKy0vLS0vLy4uLy8sLCsqNEj8wrayrKafnJiUkpKRkpOSkJCR
    k5aanZ+lqqyxwmg+NDM2NjAsKyoqKSotNDItLi8tMDgzLjIxLCwuLywsLispLCsqLC4rKy4vLi8xMDA1MjAzNDAvMC8tLCsoJScuSLysrKuknJaRj46NjY+R
    kY+PkJihpqq1v8ZxQDgtIyYzOzEtLi4yO0RIU1M/ODY5PDw1Li0rKywtLCwsKikrLS8vMDIxMTg8PTxCSD07Rkg8PkE5MzU2Ly0vLikoKikjIjW6pqKfn5yS
    jIyMi4yPk5WVlpeetfdqXkk+Ni8tKiYnMkxfTUNCTujJydDdYUE2MzQ0MComJSUlKSwqKi4tKi46ODU+Qzc4U088S/BFOk9WPDxVQTI5PzMwOjQuMTQtLDMx
    Kicyx6Obm52bk42LjI2OkJebnJyep9MyLjc5My8sKikqLDndwt9QUm7Pv8XjVUEzKysrKycjIB8iJikqLC8uLzY8QElLR0ZIT1lTVVdRSkdLSkNBRT05Ozw4
    Nzk3NTU2Njc3NjU2NS0rSKeYl5qal4+KiYuOj5OaoJ+epLk7JicxNS4sKyoqLTZPyLvPTGDJyMvJZDo1LigoKygjIiIiJiwvLzM3NztDTFRXTkhIUFZMTlNJ
    QUVHQ0FERD06Pj46Oj07ODk7OTg6PDo6Ozs7OzgvMb6blZiamZSNiYuOkZSaoaajpbY+JiIqNTQtKywtLzhdv7a8017pvrzQX0MwKSclIyQkIB0eIycqLzM1
    Oz5BVu9uYHRcS1NuV0pPTERERURDQEFAPDw/PTs+PTo9Pjs8Pj8+PUBEQD5BQT07Mi/YnZOUmJqWjYmJjJCUmZ+np6ixTSUeIy4zLisrLTI9V8m2tsp+2snH
    01Q5LikmJCIhIiAeHycqLDM6Oj9RWmPf3XJqaVNZcVNHTk1BQ05LP0ZMQD1IRj0/Qj47PUA9O0BDPT9JRUFKS0VJSD9ARTgtM7mak5abnJWMiYuPlZmdo6iq
    sNgtHx4oNTYrJyw3Q2jGt7CxvdXLu8DrRjIqJyMfHx8eHh4gJiswOj1CW+3g1M7O0u1tblZMTktDQEJBP0BGRUBESUVERkdFQUFFQT9BPz9BQEFFRERJR0ZL
    SkVHTEM9QkQ2LTW6mpKVm5yUi4iLj5Wam52iq7PwLSQpMjcxKyowSNrPzL24ur7BxsvcSjYvLCciIB8eHh4fISYqLjA1PktRXvPufHt9cltYYFBHS0tDRUpG
    Q0dJRURISERERURDQD9DQz5ASEM/SEpGSEpMTUhITElHR0RFRT4+Qj00L0eqmpibnpySjImMkpaXl5qcoa75ODM2PkMzKSs5VNvNzMi9ubvByMjlRDo1LSgl
    IiAfICAgIicrLC83PD9JVlZTWmNcTlFaTERLTkZITEpISUpKS0lISEZEQUJCPz5AQD4/QUBDRUNIS0ZITUxKS1BOSUlPT0dHTU1BQUtENTPvp5ybnqCck4yL
    jpWYl5eZnaOxXDtATEg+MywtPtHG3NG+uru5ub/XdlQ8MS4rJSAgICAfISQmKS0xNDlCSU1RVlhWUlBPTEpHRkdFRUVFR0dHSUhHSEdIR0JDSUI/RkU/QUVG
    RUVJTUlJT1BNTVBPTU1OTUtMTExMS05OS0pMS0E5Pr6inJ2ioZqRjY6SmJqZmZqfqb1ZP0VgXD4vLjpcy8DEyb+2tLi7vcxhST42LSklIR8gIB8fIiYpKy41
    ODxGTEpMUlFLSUlIREFDRUJBRUhISEtNTEtMTktJSUlJRkdIRkdISEpNTEtSU1BUV1lWUlRaVE5VWFBPUVhTTlpeU1ReW1FQTkI6UK6fnqGjn5iQjpCXm5qa
    m52ksntBR1lbTTswNVDFu728uLOysLG3v9VgRDkxKycjICAgHx8iJSgqLTE3O0BJSkxNSUlIRkRAPTw+QUE+P0ZHRkpPTUpOTkxNUFFJR0tWU0pMV11XWm1n
    XWJ+c2BeW1xWVV1TSk5cWU9OWGBgX1xZXv5pUVFZVEU7PdSroaKnpZ2XkpKVmpycnZ+jqrtaP0VXXU0/PUbtwbizsLCys7Gusb3QW0A5NC0oJSMgHh4hJScn
    JicrNT4/Ozg5PUdOSz85Njk+QT46ODk7PkFEQj9AREdMUE9OT1lvbVpXZ97S2/5ncNzP0eFt99ja+3P9c3ji2XlUXvPl29r8U1TnzM7xV0xOceB0SkFVwK6r
    q6ypop2am52fn56eoKattrm4ucDVYlfxy8bM3OLRxLy5vMfPz8vO6VRDOzc1MSwpKSkoJygnJygqLCwtLi8xNDg6OTk6Ojw/REA8Ojw+Q0ZDPTxARklKTEtJ
    TFhmbW9taf7d193k4Nzc2NLT2+He3dvW2Ot959zg8Prs4d/m93b04N7tcWVdW2BlXVz/zr+5tbSyrqikpKWmpqSjpKirrq+vr7W7wMbIxcTJ0dvc187KydDg
    7+ng3u1bRz8/QT46NS8tLS4uLS0sKysuMDAvLy8yOT07ODc5PkRHQj4+QUhMTEdDRUpSWVZOS09damtmYV9p8+jt7ebq8Obb2dve6fbl1dPd7v344tbZ8Gx2
    697c5HBgaPTq9WxeWFpv3NDP0tLMwLiztbi5ta+trbC2t7SwsLS6vr68ur3DzM/Mx8jP3unj3d/1YllbYV1QSUZHSkpFPjw8P0E/PDo6PD4/Pj08PT9CQ0RE
    REVGSUxNTU1MTVBXWVdTUlZbYGJeWlthaWtraWdpcX19en39+fXx7uzt7u7t6ubk6O3t6ubk5Ojt7+3p5+rx+fr29vt6d/3r4d7d3NjRzMrKysnGw8HBw8TE
    wcDBxMfIx8bHys7Qz87O0trh49/d4vVrZWhtal9WUVFUVlJOS0pMTU5MSklKTE1NTEtLTU9RUE9PUFRXWFZVVllcXl1cXF5iZGRiYmVpa2tqamxwd3l2dXd8
    +/b1+fr28O3s7fDx7uvp6evt7uvp6evt8PHu7O3x+f389vDu7/Hu6ubh397e3drY1tXV1dXT0tLT1NXV1dbX2Nrb29zd3+Ll5+ns8fl+eXVva2dkYmBfXVxa
    WllZWVhYWFhYWVlZWVpaW1tcXV1eXl9gYWJjZWZnaGpra2xtb3BzdHV2eHp8fv/+/fz5+ff39fX08/Lx8PDw7+/u7u7u7u7t7e7u7u7u7u/w8fLy8/X3+Pf1
    9PPy8fDu7Orp6Ofm5ePi4uHh4eDh4eLi4+Xm6Onq7O3v8PP1+Pz/e3l3c3BubGppaGZlY2JiYWBgYF9fYGBgYWJiY2RlZmdpaWprbG1ucHBxc3V3eHp6fH7+
    /f37+/v6+fn4+Pj39/f29vb39vb19vb29vX19fX19fX19fT19fb39/f3+Pn5+/v8/P38+/v7+vn49vb19PPz8/Lz8/T09fb3+Pj5+/v9/v7/fXx7enp6ent7
    e3p7e3t7fH18fX7+/f38/P38/Pz8/f39/f39/v7+/v9+fn19fX18fHx8fX19fX19fn5+ff9+fv///v39/Pv7+vr7/Pz+/v9+fn5+fn19fHx8fXx7e3p6e3t7
    fHx9fX7+/v7+/v79/f38/Pv7+/v7/Pz8/f3/fn5+fX19fX19fX19fHt7ent7e3x7fH1+/37///7+/f39/P37+/r7/Pz8/f7+fn5+fX19fn59fn19fX19fX59
    fn5+fX19fXx8fHx8fX19fX5+fn7//v79/f38/Pz8/Pz8/Pz+/n5+fn5+fn59fn5+fn59fX18fXx9fX19fn5+fn7/fn5+fn19fn5+fn5+/////35+//7+/v79
    /P38/f39/f7+//7+/v5+fn5+fn59fX18fX19fX18fX19fn7/fv//fv9+/37/fn5+fn7///7+/v7//v/+/v7+/v7+/v7+/v7+///+fv/+//////9+fX19fHt8
    fH19fH59fn5+fn5+fn5+//79/f39/f3+/v7/fn7///7//v///v//fn5+fn5+fv9+/////n5+fn5+/35+fXx9fHx8fX19fn5+fv7+//9+fn7+/Pj4+n18eXr+
    +358eXJ6+/Ty7vb5enV1e3v69fby7/z3e355+W54Z3B1eG1wanPt5eTp/2hiZvPg3+xvWVZZcOfW1tnu/Gtpa/z4fnpsa19rbnZ+6+7l3t7l5PV8/+Xq7ut8
    aF5kXmNhX1ldbe7o2d3wX2ZXXH7e39jmdmhvb/jm3t7Z2+tlZ1ljdfTx92daWVxl7d/b2utqYl1oet7p3HbufvTt7O1t/Hd+7PV1bGNhXe913/9sYVZdfufs
    3/h2+unf2+V1YGJu09nN2OBVVEtSXW/r4G58YmxoZG58b2jdaOni4+rd3OPd6etrYH5mbuX96Xn9a15qWlZe8v7t1l5eYVF499HOy9XtZV53Z9TT+GtcXU31
    +eRhXE5P7GXU5XVm/N/dw8vg3VpWW+pg2uxPbE1haPfj83ZpX/pbx1fO+lvrZutv599gz0jg8Ffe6fBidvNY+OzubvDMXendVl3tXtfradRL31x83Pvt7GVS
    e3t20+pofl1r9+/q5mrrVult4uf+41lp3V7a735e7FHX+F3RVfz1W+ji7FzbUXnpXs/QSMhVbX7p2lztZOZLz3dc22Jid9xTy0zPU/TkbffcYvr19VvXeV/p
    XuVVzlXTV/DvXd/r9W7dVtpX8mfaYt9taf1mbd5t1VTgWWbVUtBz/F7OSt7mad/3V9ZeW89Y9exr4GRp2lbdYNVKyE3fbOdc6eNSzl3qad1fe+BX1lzuWtFa
    6eJRzkS/P8FL2W5YyUO/QsdQ5PFY11bidu7kT9RmaOJd2FfWW+Fd32X07npe1Vjn9elgcOBb4vrtZdtP1/hZzlTjXOFPxULFU3Do9V7v3mDfZe9p93fr8lnG
    Pr0+w0fMUddb9OdqctxY4WbfUM1S2WNw93b18WThYd1Y0E/OTMhI0XhPx0DAR81T3WrmU8pLzU7MRcNHzGBl21tp0EzNWvR193XpZPjpXdtb4XF98F/aVNhm
    bNJLzE/XYOxv6/Zc2U/KSMpU991Py0/hcel4cvjxbe9dzj+7PcdjWNhhcNph9nPcTs9b6O/yW9pb+e51+HnybXxw7fFl6/xg2Vbd8l/eaWnma+5w4F/3927w
    a/nbTc1S9/TpYuBn4lnldepn10/NS9fuW+bgTsxIzE/MTM5dfnfqWtBLy1DUV9x1ZNZO0FbbXeFg2VXSVOHwWNdnadlV317eWdNX3Wrwb2LXTcRAvkDKUNVY
    0VjbXdlOyETDR89a3lPUU+D+7lnba+lYz0/TU9VwXNhf+d1Ny1Hv5FzoaeNs93v3913gb+po42b1Z9tPzFTsYtNHxE3u10nERMtR0Fjk303MS81LykfFRsdM
    z1zoY+Ze2lTVT9FQ1mL26G1s4FzndO5e2FbeX+3jWNJW32XuZdNMx0fJTNFU01HWYfnmX+lt4VbZX2zgWN5n5FvSUtlldt1U0VDNSchO3+pf3ml141fUVNdU
    z07QV99m7mrtb3TfVs9T3vxYzlDYXuhh3VbTXHvfUc9Y5P/2e2nfY/F3/vB0a+Ba1VDPTdNc7e5i9+hk6vhu5GPmYux0ee1r5FzeZvl79GDVT89R0lDNSMVJ
    0Wf4/HL1bPpr6WPubuth6vRn5GHWT81V43Nq3l/lb2nbUMxQ3Hxp7vZk8upa11jgcGvjXtlY1FrfZ3nwaeZj52XoavJxduZZ007QVeL6c2jUTs5W4/dtcuVh
    +elf3GDobetf4WruZ/f4afHsZ+Jh7utY0lfjZuJa2lvl/nHt+WHjavnrae3zX+Vpfep4Zt9Z3WTmZuN9Zd1OykrPYWzmYuBYz07OUdxndHHfWdxqb91Y1F/7
    31rdXu1w61/YV9hb3FTQUtpf7Wn4eflv52HfW9lWz0rFRcpV3mjnZN92ZNlb5X1r7n5h2E/WWOT+auRh5nd7a91RyknNVd5n9Opd2Fnea2veZXDfWuh7e/j7
    +3b1ZOZi7H72cnp97lzQTtRkcfnhUs9c+uFd6vFsZc5GxUjKS8xLzEnNVONs4V3VUs9V5fBq7GzwcP1u3lbWW+d3fXLoaXHdUtRW2FrbWddZ43n0bO5zcPH6
    XdBM01389uZYz1Df713YXuzqXOz7Y+V5bOt9eP19deprfP5k52nrefh07mzqeXDiaGnZUdhrZ9pb53H/ZtZOzU3XXdlOyk7WaWXeXun67333cuti6XV2eW5z
    fWjp8mzicV3RTc9W22boZeBg53Ltbudo9233Z95g529u52Pz62PmfW3mZOtt8WvfXeXxXuFm5l7cW9VQ1lrZXd78W+Zwaupxd+x4buxu5WvhX+X/W9NP1Gl4
    8vNb22hz5mr6ePtq6G1t3lXXW91h3F/maOBf21zdX/R+dfRy53L3ffZxdPFj3lnfXez8at9d2VnWXN9h42HlaOhq6GHjYN5c3Wp752Ly6VnZZ3bt7mLqbvv/
    fXbqY+1+an3tc/DvZPR6ad5b23J29G5w7HzlZ+pw8255/eti12xb3V9+6GLs51TXaVjSZnXZVuPwW9p3bORt/Ohb225t7G9882HbZ17cW/frae7pXdZc8PXn
    aOBc4mn+fH315GntX+5r41ndXOR4aHHeZdlr/vB1a+dp+t9r+Hhq7npu8HtzeXd5dO928uxu9HVy8/5x7mPp8G3wfvf6efz3fvD5bHl7+2zpZOtue3L4fXju
    eHTsaOd7c+t2dPHxb/B19X57eH72fPFua+578PFu+/Zsfmv69Pb9bXBw+fd17e5+eH1q5uzr9HD+d2pwdn786211b/D8b/D6eXl5cnL6537/7u3+fv19a/Z0
    dnH/eXlv8vH68/h5+ftu/Hl89X18+H33/XF3fnF+dnf7/Xf3eOrx9O94cfp0+Phz83p2+HBx9HX2emz+/HL5d33sffh3e/Dw/vl7/Ph4dHl5/3Nxevr39H58
    fv97//727/h5dHV+fXr3/HJ4cW3++O3zffX7ePf5+/P5fXdueP56+vl8e3Z0cH1++3x3e3v+9fD18vj9//36+/18fXV3fH77/f3/eHN4eHv+/v94cnd9/PLw
    9Pj9fX18+PT5/XlydXd8/Pr7/Xl2dnn8+v3+fn18fvv6+fj9fXt6fX17fn18fn3//Pz8/X5+fv79/P7///7+/v//fXt8e3t9fX5+fn59fH1+/37+/f39+/z7
    /P39fnx9e3t9//7+/v5+///+fnx9fHx9fv79/f3+/v9+fX19fX1+fv79/f7+fn19fX19fX1+fv/+/fz8/X7/fX59ff79/f7+//9+fn59fH19fH19fn7///79
    //7////+//5+fn5+fX5+fv/+//7+////fn7/fn5+fv7+/v7+//9+fn59fH19fX7+//7///5+//9+fX5+/////v7+/v9+/35+fn5+fn5+fn5+fn5+fv///v7/
    fv9+fn59fn5+fv7///7/fv///n5+fn7//v7+/v/+/35+fn19fn1+fn7/fv////9+/37/fn5+fn7///7//v//////fn5+fn5+/37//v9+fn5+fn1+fn5+fv//
    fn7//35+fn5+fn5+fn7////////+/v7///9+fv//fn7/fn5+fn5+fn5+fn5+fn5+fn5+///+/v7+fv//fn5+fn1+fn7+//7+/v9+fn5+fn5+fv////7+/n5+
    fn59fn1+///+/v7///9+fn5+fv/////+//9+fn5+fn7////+/v///35+fn1+fn7//v7+/v7+/359fX5+fn7+/v79/v7//35+fX1+fn5+//7//v9+fn5+fX5+
    fn5+//7//v//fn5+fn5+//7//v7+/v//fn5+fn5+fn7/////fn5+fv9+fn5+fv////////9+fn5+fn5+fv////7///7///9+/35+fn7/fv//fn5+fn5+fn5+
    fv//////////fn5+fn5+fn5+//7+/////37///9+fn5+/////37/fn7/fn7/fn5+fn5+fn7/fv//fv///35+fn1+fn7//////v7+/v///35+fn5+fn7//v7/
    /35+fn5+fn7/fv//fv7/fn5+fn5+fn5+fn7/////////fv//fv9+fn5+fn7///7/////fn5+fn5+fn5+fn7/////fn5+fn5+fn7////+///+/35+fn5+fn7/
    ////////fn7/fn5+//9+////fn5+fn5+fn5+fv//fn7/fv9+////fn5+fn5+fv9+fn7/fv/+///+////fv//////fn5+fn5+fn5+fn5+fn7//35+fn5+fn5+
    fv/////+/v///35+fn5+/37///////9+fn5+fn5+fv9+fn5+fn5+fn5+fn5+fv/////+/v7//35+fv9+fv//fn5+fv9+/35+fv9+fv9+fn5+fn5+fn5+////
    /v9+fn7/fn5+//7+/v7+//9+fn59fn5+fn7//////v9+fn5+fn5+fv9+//////9+/35+fv9+fv//fn5+fn5+fn5+fv////////7/fn7/fn7/fv/+fv//////
    fn5+fn5+fv////9+fn5+fn5+fn5+////fn5+fn5+fv///////v/+////fn5+fn7/fv////9+fn5+fn5+fv9+fv///v7//35+fX59fn5+///+/v7+/v//fn5+
    fn5+///+/////35+fn5+fn7////+///+/v9+fn5+fn7///7+/v7/fn5+fn19fX5+fv///////////35+fv9+//////7+////fn5+fn5+fn5+fv////9+fn5+
    fn5+fn5+fv/+/v7+/v7//35+fn5+fv///v//////fn1+fn5+fv//////fn5+fn5+fn5+fv///////v//fv9+fn5+fn5+fn5+////////fv9+fn5+fv//fn7+
    //////9+fn7/fv///////35+fn5+fn5+fn5+fn7///////9+//9+fn5+//////////9+fn5+fn5+////////////fn5+fX5+fn5+fn7//35+fn5+fv//////
    /////v//fn5+fn5+/////////35+fn5+fn5+fn7/fv9+//9+fn5+fn5+fn5+fn5+/37/fn7/fn7///9+////fv//////fn5+fn5+fn7/fv///////35+fn5+
    fn5+/////////35+fn5+fn5+fv9+//////9+fn5+fv9+//7+/v7///9+fn5+fn5+fn7//////35+fn5+fn5+fn5+/////////35+fn5+fn5+fn7/fv9+fn5+
    fn5+fn5+fv//////////fn5+fn5+fv///////////35+fn5+fn7/fv9+fn5+fn5+fn5+fv//////fn5+fn5+fn5+fv//fv9+//9+fn7/fn7/fv9+fv//fn7/
    fv//////////fn5+fn5+fn5+fn7/fv///35+fn5+fn5+////////fn5+fn5+fn5+fn5+fn5+fn5+/35+/35+////fn5+fn5+fv//////////fv///////37/
    fn5+fn5+fv9+fn7/fn5+fn5+fv////////9+fn5+fn5+fn7//////35+fn5+fn5+fv////7///9+fn5+fn5+fv////////9+fn5+fn5+fn5+//////9+fn5+
    fn5+/35+//////9+fn5+fn5+fv///v7//////35+fn5+fv//fv////9+fn5+fn5+fn5+fv///35+fn5+fn5+fn5+fv//////////fn5+fn5+fn5+fv9+fv9+
    /35+fn5+fn5+fn5+fv////9+fn5+fn5+fn5+/////////35+fn5+fn5+fv//fn5+fv///35+fn5+fv9+fn5+fn5+fn5+fv9+fn5+fn5+fn7/fv////////9+
    fn5+fn5+//////////9+fn5+fn5+fn5+//////9+fn5+fn5+fn7/////////fn5+fn5+fn7/////////fn5+fn5+fn5+fn7/fn5+fn5+fn5+fn7///////9+
    /35+fn5+fn5+fn7/fn5+fv//fv///35+fn5+fn5+fn7/////////fv//fn7//35+//9+fn5+fn5+fn5+fn5+fn7/fn5+fn5+fn5+fn5+fv9+////fn7///9+
    fn5+fv9+fn5+fn5+fn5+fv////9+fn5+fn5+fn5+////////fn5+fn5+fv////////9+fn5+fn5+fn7/////fn5+fn5+fn5+fn7//////37//35+fn5+fv//
    fn7/fn5+fn5+fn5+fn5+//////////9+//9+/35+////fv//fn5+fv9+fn5+/37/fn5+fn5+fn7/////////fv9+fn5+fn5+//////9+fn5+fn5+fv//////
    //9+fn5+fn5+fn7//////////35+/37//37///9+fn5+fn5+fv//fv//fv9+/35+fn5+fn5+fn5+fn7/fn5+fn5+//9+/////37/fn7/fn5+fn5+fn7/////
    fn5+fn5+fn5+/35+fn5+fn5+fn5+//9+/35+/37/fn5+fn5+//////9+fn5+fn5+fv//fv//fv9+fn5+fn5+//////////9+fn5+fn5+fv//////////fn5+
    fn5+fv9+//9+fn5+fn5+fn5+/////////35+fn5+fn5+////////////fn5+fv//fn7/fn5+fn5+fn5+fn5+fn5+fn5+fn7/fv//fn5+fn5+fn5+fv//////
    /////35+fv9+fv//fv9+/35+fn5+fn5+fn5+fn5+fn5+fn5+fn5+fn5+/35+fn7/////fv///37/fn5+fn5+//9+fv//fv//fv//fn5+fv//////////////
    ////////////////////////////////////////////////////////////////////////////////////////////////////////////////
    """
}
/// One launch, one local video call, one synthetic utterance. Guarded by the call lock.
struct DebugInputMediaCanary {
    static let flag = "--pal-input-media-canary"
    static let manualFlag = "--pal-input-media-canary-interrupt"
    static let frameBytes = 1920
    static let maxBytes = 12 * 96_000
    static let startupSeconds: TimeInterval = 30
    static let quietSeconds: TimeInterval = 0.8
    private(set) var scope: MuseWakePhraseRegistrationScope?
    private(set) var status = "disabled"
    private var available: Bool
    let manualMode: Bool
    var wantsActivation: Bool { available }
    private var deadline: TimeInterval = 0
    private var pcm = Data()
    private var offset = 0

    init(arguments: [String]) {
        manualMode = arguments.contains(Self.manualFlag)
        available = arguments.filter { $0 == Self.flag || $0 == Self.manualFlag }.count == 1
            && !arguments.contains("--pal-precall-context-canary")
            && !arguments.contains("--pal-precall-auto-canary")
    }
    mutating func arm(localVideo: Bool, scope: MuseWakePhraseRegistrationScope?, now: TimeInterval) {
        guard localVideo, available else { return }
        available = false
        guard let scope, now.isFinite else { status = "unavailable"; return }
        self.scope = scope
        deadline = now + Self.startupSeconds
        status = "armed"
    }
    mutating func clear(reason: String) {
        if scope != nil { status = reason }
        scope = nil
        deadline = 0
        pcm.removeAll()
        offset = 0
    }
    mutating func expire(now: TimeInterval) {
        if scope != nil && (!now.isFinite || now >= deadline) { clear(reason: "expired") }
    }
    mutating func begin(pcm: Data, scope: MuseWakePhraseRegistrationScope?, eligible: Bool, now: TimeInterval) -> Bool {
        expire(now: now)
        guard status == "armed", let current = self.scope else { return false }
        guard current == scope else { clear(reason: "scope_changed"); return false }
        guard eligible else { return false }
        guard !pcm.isEmpty, pcm.count % 2 == 0, pcm.count <= Self.maxBytes else {
            clear(reason: "fixture_invalid"); return false
        }
        self.pcm = pcm
        offset = 0
        deadline = min(deadline, now + Double(pcm.count) / 96_000 + 2)
        status = "sending"
        return true
    }
    mutating func next(eligible: Bool, quiet: Bool, now: TimeInterval) -> (pcm: Data, scope: MuseWakePhraseRegistrationScope, deadline: TimeInterval, last: Bool)? {
        expire(now: now)
        guard status == "sending", let scope else { return nil }
        guard eligible, quiet else { clear(reason: "interrupted"); return nil }
        let end = min(pcm.count, offset + Self.frameBytes)
        var bytes = Data(pcm[offset..<end])
        offset = end
        if bytes.count < Self.frameBytes { bytes.append(Data(count: Self.frameBytes - bytes.count)) }
        let last = offset == pcm.count
        if last { pcm.removeAll(); status = "queued" }
        return (bytes, scope, deadline, last)
    }
    func permits(scope: MuseWakePhraseRegistrationScope?, eligible: Bool, quiet: Bool, now: TimeInterval) -> Bool {
        guard let current = self.scope else { return false }
        return (status == "sending" || status == "queued") && current == scope && eligible && quiet && now < deadline
    }
}
#endif
