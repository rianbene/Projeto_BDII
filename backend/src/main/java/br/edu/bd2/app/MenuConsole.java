package br.edu.bd2.app;

import java.math.BigDecimal;
import java.util.Date;
import java.util.List;
import java.util.Scanner;

import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.CommandLineRunner;
import org.springframework.stereotype.Component;

import br.edu.bd2.dao.ClienteDAO;
import br.edu.bd2.dao.DepartamentoDAO;
import br.edu.bd2.dao.FuncionarioDAO;
import br.edu.bd2.dao.MedicamentoDAO;
import br.edu.bd2.dao.UnidadeFarmaciaDAO;
import br.edu.bd2.dao.VendaDAO;
import br.edu.bd2.modelo.Cliente;
import br.edu.bd2.modelo.Departamento;
import br.edu.bd2.modelo.Endereco;
import br.edu.bd2.modelo.FormaPagamento;
import br.edu.bd2.modelo.Funcionario;
import br.edu.bd2.modelo.Medicamento;
import br.edu.bd2.modelo.UnidadeFarmacia;
import br.edu.bd2.modelo.Venda;
import br.edu.bd2.persistencia.Jpa;
import br.edu.bd2.service.CargaDadosService;

@Component
public class MenuConsole implements CommandLineRunner {

    @Autowired
    private CargaDadosService cargaDadosService;

    private final Scanner sc = new Scanner(System.in);

    // DAOs com contexto próprio (vendasPU, RESOURCE_LOCAL): o GenericDAO
    // abre o EntityManager e controla begin/commit/rollback por operação.
    private final DepartamentoDAO departamentoDAO = new DepartamentoDAO();
    private final UnidadeFarmaciaDAO unidadeDAO = new UnidadeFarmaciaDAO();

    @Override
    public void run(String... args) {
        int opcao = -1;
        while (opcao != 0) {
            System.out.println("\n=============================================");
            System.out.println("   SISTEMA OLTP - REDE DE FARMÁCIAS (BD2)");
            System.out.println("=============================================");
            System.out.println("1. CRUD Departamentos");
            System.out.println("2. CRUD Unidades da Farmácia (Lojas)");
            System.out.println("3. Executar Carga de Dados (2.000 vendas)");
            System.out.println("4. Registrar Venda (demonstração JPA -> ETL -> DW)");
            System.out.println("0. Sair");
            System.out.print("Escolha uma opção: ");
            try {
                opcao = Integer.parseInt(sc.nextLine());
            } catch (NumberFormatException e) {
                System.out.println("Erro: Digite apenas números!");
                continue;
            }
            try {
                switch (opcao) {
                    case 1: crudDepartamento(); break;
                    case 2: crudUnidadeFarmacia(); break;
                    case 3: cargaDadosService.executarCarga(); break;
                    case 4: registrarVendaDemo(); break;
                    case 0:
                        System.out.println("Encerrando aplicação...");
                        Jpa.fechar();
                        break;
                    default: System.out.println("Opção inválida!");
                }
            } catch (Exception e) {
                // Mantém o menu vivo durante a demonstração (ex.: FK ao excluir).
                System.out.println("[ERRO] " + e.getMessage());
            }
        }
        sc.close();
    }

    private void crudDepartamento() {
        System.out.println("\n--- CRUD DEPARTAMENTO ---");
        System.out.println("1. Cadastrar | 2. Listar | 3. Atualizar | 4. Remover");
        System.out.print("Escolha uma operação: ");
        int op = Integer.parseInt(sc.nextLine());
        if (op == 1) {
            System.out.print("Nome do Departamento: ");
            String nome = sc.nextLine();
            System.out.print("Descrição do Departamento: ");
            String descricao = sc.nextLine();
            departamentoDAO.salvar(new Departamento(nome, descricao));
            System.out.println("Departamento cadastrado com sucesso!");
        } else if (op == 2) {
            List<Departamento> lista = departamentoDAO.listarTodos();
            System.out.println("\n--- Lista de Departamentos ---");
            for (Departamento d : lista) {
                System.out.println("ID: " + d.getId() + " | Nome: " + d.getNome() + " | Desc: " + d.getDescricao());
            }
        } else if (op == 3) {
            System.out.print("ID do Departamento para editar: ");
            Long id = Long.parseLong(sc.nextLine());
            Departamento d = departamentoDAO.buscarPorId(id).orElse(null);
            if (d != null) {
                System.out.print("Novo Nome: ");
                d.setNome(sc.nextLine());
                System.out.print("Nova Descrição: ");
                d.setDescricao(sc.nextLine());
                departamentoDAO.atualizar(d);
                System.out.println("Departamento atualizado!");
            } else {
                System.out.println("Departamento não encontrado.");
            }
        } else if (op == 4) {
            System.out.print("ID do Departamento para remover: ");
            Long id = Long.parseLong(sc.nextLine());
            departamentoDAO.excluirPorId(id);
            System.out.println("Departamento removido!");
        }
    }

    private void crudUnidadeFarmacia() {
        System.out.println("\n--- CRUD UNIDADE FARMÁCIA ---");
        System.out.println("1. Cadastrar | 2. Listar | 3. Atualizar | 4. Remover");
        System.out.print("Escolha uma operação: ");
        int op = Integer.parseInt(sc.nextLine());
        if (op == 1) {
            System.out.print("Nome da Unidade: ");
            String nome = sc.nextLine();
            System.out.print("CNPJ (14 dígitos): ");
            String cnpj = sc.nextLine();
            System.out.print("Telefone: ");
            String telefone = sc.nextLine();
            System.out.print("Rua: ");
            String rua = sc.nextLine();
            System.out.print("Número: ");
            String numero = sc.nextLine();
            System.out.print("Complemento (opcional): ");
            String complemento = sc.nextLine();
            System.out.print("Bairro: ");
            String bairro = sc.nextLine();
            System.out.print("Cidade: ");
            String cidade = sc.nextLine();
            System.out.print("Estado (UF - 2 letras): ");
            String estado = sc.nextLine();
            System.out.print("CEP (8 dígitos): ");
            String cep = sc.nextLine();
            Endereco end = new Endereco(rua, numero, complemento, bairro, cidade, estado, cep);
            unidadeDAO.salvar(new UnidadeFarmacia(nome, cnpj, telefone, end));
            System.out.println("Unidade Farmácia cadastrada com sucesso!");
        } else if (op == 2) {
            List<UnidadeFarmacia> lista = unidadeDAO.listarTodos();
            System.out.println("\n--- Lista de Unidades ---");
            for (UnidadeFarmacia u : lista) {
                System.out.println("ID: " + u.getId() + " | Loja: " + u.getNome() + " | CNPJ: " + u.getCnpj() + " | Tel: " + u.getTelefone());
            }
        } else if (op == 3) {
            System.out.print("ID da Unidade para editar: ");
            Long id = Long.parseLong(sc.nextLine());
            UnidadeFarmacia u = unidadeDAO.buscarPorId(id).orElse(null);
            if (u != null) {
                System.out.print("Novo Nome da Loja: ");
                u.setNome(sc.nextLine());
                unidadeDAO.atualizar(u);
                System.out.println("Unidade atualizada!");
            } else {
                System.out.println("Unidade não encontrada.");
            }
        } else if (op == 4) {
            System.out.print("ID da Unidade para remover: ");
            Long id = Long.parseLong(sc.nextLine());
            unidadeDAO.excluirPorId(id);
            System.out.println("Unidade removida!");
        }
    }

    private void registrarVendaDemo() {
        List<Cliente> clientes = new ClienteDAO().listarTodos();
        List<UnidadeFarmacia> unidades = unidadeDAO.listarTodos();
        List<Medicamento> medicamentos = new MedicamentoDAO().listarTodos();
        if (clientes.isEmpty() || unidades.isEmpty() || medicamentos.isEmpty()) {
            System.out.println("[AVISO] Execute a carga de dados (opção 3) antes de registrar a venda.");
            return;
        }

        System.out.println("\n--- REGISTRAR VENDA (DEMO) ---");
        System.out.println("Medicamentos disponíveis (10 primeiros):");
        medicamentos.stream().limit(10).forEach(m ->
            System.out.println("ID: " + m.getId() + " | " + m.getNome() + " | R$ " + m.getPrecoBase()));
        System.out.print("ID do medicamento: ");
        Long medId = Long.parseLong(sc.nextLine());
        Medicamento med = new MedicamentoDAO().buscarPorId(medId).orElse(null);
        if (med == null) {
            System.out.println("Medicamento não encontrado.");
            return;
        }
        System.out.print("Quantidade: ");
        int qtd = Integer.parseInt(sc.nextLine());

        // Cliente, loja e funcionário escolhidos automaticamente entre os já cadastrados.
        Cliente cliente = clientes.get(0);
        UnidadeFarmacia unidade = unidades.get(0);
        List<Funcionario> daUnidade = new FuncionarioDAO().listarPorUnidade(unidade.getId());
        if (daUnidade.isEmpty()) {
            System.out.println("Unidade sem funcionário cadastrado.");
            return;
        }
        Funcionario funcionario = daUnidade.get(0);

        Date agora = new Date();
        Venda venda = new Venda(cliente, unidade, funcionario, agora);
        venda.adicionarItem(1, med, qtd, med.getPrecoBase(), new BigDecimal("0.00"));
        venda.setObservacao("Venda de demonstracao JPA -> ETL -> DW");
        venda.registrarPagamento(FormaPagamento.PIX, agora,
                "TXN-DEMO-" + System.currentTimeMillis()).confirmar();
        new VendaDAO().salvar(venda);

        System.out.println("\n[SUCESSO] Venda persistida via JPA!");
        System.out.println("ID da venda: " + venda.getId());
        System.out.println("Cliente: " + cliente.getNome() + " | Loja: " + unidade.getNome());
        System.out.println("Valor total: R$ " + venda.getValorTotal());
        System.out.println("\nRoteiro da demonstração (pgAdmin):");
        System.out.println("1) OLTP: SELECT * FROM venda WHERE id = " + venda.getId() + ";");
        System.out.println("2) ETL:  CALL dw_estrela.executar_etl();");
        System.out.println("3) DW:   SELECT * FROM dw_estrela.fato_venda WHERE id_venda_origem = " + venda.getId() + ";");
    }
}