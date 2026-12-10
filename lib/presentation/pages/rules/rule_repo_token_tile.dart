import 'package:flutter/material.dart';
import '../../../core/market/rule_repo_github_direct_helper.dart';

/// 可选仓库直提 Token 折叠配置条（支持大规则免中继直连建 PR）
class RuleRepoTokenTile extends StatefulWidget {
  final TextEditingController controller;
  final bool disabled;

  const RuleRepoTokenTile({
    super.key,
    required this.controller,
    required this.disabled,
  });

  @override
  State<RuleRepoTokenTile> createState() => _RuleRepoTokenTileState();
}

class _RuleRepoTokenTileState extends State<RuleRepoTokenTile> {
  bool _expanded = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    RuleRepoGithubDirectHelper.loadSavedToken().then((saved) {
      if (mounted && saved.isNotEmpty && widget.controller.text.isEmpty) {
        widget.controller.text = saved;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasToken = widget.controller.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.disabled ? null : () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(
              children: [
                Icon(Icons.vpn_key_outlined, size: 15, color: hasToken ? theme.colorScheme.primary : theme.hintColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    hasToken ? '直提凭据已配置（将免中继直提审核）' : '可选：配置个人仓库 Token 直提（免中继）',
                    style: TextStyle(fontSize: 12, color: hasToken ? theme.colorScheme.primary : theme.hintColor),
                  ),
                ),
                Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: theme.hintColor),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          const SizedBox(height: 6),
          TextField(
            controller: widget.controller,
            enabled: !widget.disabled,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: '仓库访问凭据 (PAT，可留空)',
              hintText: '留空则优先走社区直连通道',
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 17),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
